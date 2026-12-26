# Silah Project Guide

This file is the durable handoff for anyone working on this repository. Keep it current whenever project rules, architecture, important flows, or implementation status changes.

## User's standing rules

- Do not add mock, demo, or hardcoded business data. Masjid, prayer schedule, notices, membership, finance, device, and user data must come from the backend and database.
- When a feature changes or introduces persisted data, connect the Flutter flow to a real backend API and the backend to the database. Do not stop at a UI-only implementation.
- FCM must reuse the device's existing token. Do not repeatedly create/request fresh tokens. Save the token on-device, register/relink it to the authenticated user in the backend, and update it only when Firebase itself rotates it.
- Do not collect a separate Tamil title in create or edit forms anywhere in the app. Forms should ask for the primary title only; existing translated titles may remain readable when returned by the backend.
- Date/time input rule across the entire app: dates must be selected with a calendar picker and times with a clock/time picker; do not require users to type date or time strings. Keep date/time values backend-compatible when saving.
- Keep this file updated so another agent can continue without relying on chat history.

## Repository layout

- Docker Compose publishes the static portal on loopback port 8180 and the API on 8181. Server deployments use an existing PostgreSQL database (`silah_db` by default). The bundled database requires the `local-db` profile. The Flutter app is outside both image build contexts. Setup and initialization commands are in `README.md`.
- Compose credentials belong in the ignored root `.env`. Managed PostgreSQL initialization is opt-in. Set the intended connection host and port in the environment, including the appropriate Supabase pooler mode where applicable.
- `app/`: Flutter application (Riverpod, Dio, Firebase Messaging, local notifications, secure storage).
- `backend/`: NestJS REST API, Prisma ORM, PostgreSQL, Firebase Admin SDK.
- App API client: `app/lib/core/network/api_service.dart`. Its current API base URL is configured in `ApiService`.
- Backend routes use `/v1`; controllers and services are under `backend/src/modules/`.
- Database schema is `backend/prisma/schema.prisma`.

## Main Flutter flows

- Startup and session routing: `app/lib/app.dart`.
- Login and profile/masjid onboarding: `app/lib/features/auth/presentation/screens/`.
- Prayer and selected masjid state: `app/lib/features/prayer_times/data/prayer_times_provider.dart`.
- Masjid discovery and QR joining: `app/lib/features/masjid/presentation/screens/connect_masjid_screen.dart`.
- Member notices: `app/lib/features/announcements/presentation/screens/announcements_screen.dart`.
- Member home and navigation: `app/lib/features/prayer_times/presentation/screens/home_screen.dart`.
- FCM and local notification handling: `app/lib/core/services/notification_service.dart`.

## Existing backend notification data flow

- Registered devices are stored in the Prisma `Device` model (`devices` table), keyed by unique `fcmToken` and related to a user.
- Flutter registers a token through authenticated `POST /v1/auth/device-token`; implementation is in `AuthController` and `AuthService`.
- Masjid and global announcements are persisted in the `Announcement` model before push dispatch. They are read by the Flutter notices screen from the API.
- `AnnouncementsService` selects active device tokens from the database and calls `FirebaseService.sendPushNotification`.
- There is no separate notification/inbox table today. Announcement records are the persisted in-app notice source.
- FCM setup must use valid Firebase Admin credentials in the deployed backend; do not put credentials in source control or log device tokens.

## Current FCM work status (2026-11-22)

- The working tree already contained uncommitted FCM token caching changes in `notification_service.dart`; preserve those changes and finish them rather than replacing them blindly.
- Current caching uses Flutter secure storage for the device token and associated user ID, then calls the backend to register/relink.
- Flutter stores the existing FCM token in secure storage and does not call Firebase for a token again on every login. It links/relinks the stored token with `POST /v1/auth/device-token` and marks it linked only after the API succeeds; failed registration remains retryable on the next login.
- Firebase token refresh events cache the rotated token and update the backend. The token itself is never written to logs.
- Flutter local and Firebase Admin notifications now share the `silah_announcements` Android channel.
- Foreground pushes trigger database-backed notice refresh; opening a push routes members to Notices, masjid admins to their notice board for masjid notices, and super admins to broadcast notices. Admins can open broadcast records in the member notices view.
- Member Notices loads both masjid announcements and global broadcast announcements from backend APIs. Announcement records remain the persistent in-app notice source; no separate inbox table or schema migration was added.
- Masjid discovery keeps the public paginated directory separate from the user's connected masjids. Connect cards are marked `Connected` only when the authenticated `GET /v1/masjids/my/list` response includes that masjid; a successful join immediately marks only the selected masjid. Users can remain connected to multiple masjids.
- Firebase Admin now reads `FIREBASE_SERVICE_ACCOUNT_JSON` or Application Default Credentials. Set a real service-account secret in the deployment environment; never commit it. Invalid FCM registrations are marked inactive in the database after Firebase reports them invalid.
- `backend/.env` has no `FIREBASE_SERVICE_ACCOUNT_JSON` configured. Vercel environment variables were not inspected, so production push delivery is not confirmed until the credential is configured there.
- Validation on 2026-11-22: `npm run build` in `backend/` passed. Flutter analysis reported no compile errors; it exits with existing info-level lint notices. Tests were not run.

## Admin onboarding and prayer schedule status (2026-11-23)

- Login checks the entered number and its roles through `POST /v1/auth/check-user`; masjid admin routing uses the authenticated backend profile returned by `loginDirect`, so a mapped admin is sent to the admin dashboard.
- Admin dashboard no longer selects the first public masjid as a fallback. It resolves only masjids linked to the signed-in account.
- Masjid creation no longer inserts sample prayer times. The empty dashboard now presents “Create Your Prayer Schedule” and opens the schedule editor in the Prayer Events & Schedule tab.
- Date-range prayer editor no longer pre-fills example jamaah times. Admins must enter the masjid’s actual times before saving.
- Prisma datasource URLs now use `DATABASE_URL` and `DIRECT_URL` environment variables. Never commit database credentials into the schema or source files; keep real values in ignored environment/deployment secrets.
- Remaining requested admin work: role-aware member invites and QR onboarding review, and admin Sandha household/address/collection management. Do not represent these as complete until their Flutter, API, and database flows are connected.
- Validation on 2026-11-23: backend `npm run build` passed. Flutter analysis could not start because the installed Flutter SDK attempted to update files outside the writable project folder and was denied. Tests were not run.

## Super Admin and local prayer/Qibla status (2026-11-23)

- Super Admin now has a system overview backed by the dashboard API: active masjid/user counts, device-active users in the last 30 days, pending requests, estimated monthly Sandha due, and paid/partial collections recorded this month.
- Super Admin masjid directory reads a server-paginated endpoint that includes active, inactive, pending, and rejected masjids. Search/status filters, activate/deactivate, permanent delete, and a read-only masjid detail view are connected to backend data. The detail view includes today’s saved prayer times, members/admin count, Sandha summaries, and a map link when location data exists.
- Pending request list/approve/reject routes require the Super Admin role and only pending records can be decided. Non-Super-Admin masjid submissions remain inactive and pending until approval; approval grants the creator the masjid admin role and membership. Super Admin created masjids are approved immediately.
- User management uses the existing paginated user API and now supports viewing, deactivation/reactivation, and delete. Disabled users are rejected by login and JWT validation. The last active Super Admin cannot be deactivated.
- Removed the hardcoded master Super Admin phone/OTP path from Flutter, API auth, and session restoration. Super Admin status now comes from the database user record. `prisma/seed.ts` no longer creates demo users, masjids, prayer times, Sandha plans, or notices; it seeds roles and only provisions a real Super Admin when `BOOTSTRAP_SUPER_ADMIN_PHONE` is explicitly configured. Existing database rows are not rewritten by this seed cleanup.
- When the user has no linked masjid, local daily prayer times load from the free AlAdhan coordinate endpoint using current location. The selector keeps “Local Prayer Times” after joined masjids; local results are cached on-device by date, approximate coordinates, and Asr school choice. Jamaah times are not invented; those appear only for saved masjid schedules. Location permission is required, with a user-facing iOS permission description.
- Qibla no longer assumes a fixed Tamil Nadu coordinate/bearing. It uses current GPS or saved active-masjid coordinates. The arrow continues to rotate relative to device direction; Android’s magnetic heading is corrected to true north with the platform geomagnetic field, while iOS heading is already true-north based. No placeholder direction is shown without a usable location.
- Still outstanding from the requested roadmap: targeted broadcast audiences (including selected member/masjid and Super Admin groups), special event schedule improvements, and admin Sandha household/address/collection management.
- Validation on 2026-11-23: Nest backend build passed. Direct Dart analysis found no compile errors; info-level lint notices remain. Tests were not run.

## User display preferences (2026-11-23)

- Member-facing prayer, sunrise, Ishraq, sunset, and fasting times display in 12-hour `h:mm AM/PM` format. Backend prayer-time values remain in their existing API/database format; admin schedule entry labels remain 24-hour because they configure backend values.
- The language provider stores `preferred_language_code`, migrates the prior English/Tamil preference, and offers English, Tamil, Arabic, Hindi, and Urdu through the member, masjid-admin, and Super Admin profile/settings surfaces. Shared UI translation helpers are in `app/lib/core/l10n/language_provider.dart`.
- Language is selected in member Profile, masjid-admin Settings, and Super Admin Profile and persisted locally in secure storage. Available app interface languages are English (default), Tamil, Arabic, Hindi, and Urdu.
- Language preference only localizes Silah UI strings. Do not switch user-authored/database content (`name`, notice heading/message, etc.) to another backend translation field based on this app preference; display the primary backend value as stored. Existing translated backend fields may remain readable as separate content where already exposed.
- Arabic and Urdu apply RTL text direction app-wide. Keep long labels and instructions wrapping, and avoid fixed-width language dialogs or shrinking system text scale to work around overflow.
- The member, masjid-admin, and Super Admin bottom navigation labels and key profile/dashboard headings use shared app translations. Search results display the primary masjid name; notice cards display the saved primary heading/message regardless of app language.
- Validation on 2026-11-24: targeted Dart analysis found no compile errors (87 info-level lints across touched files); `git diff --check` passed. The Dart SDK emitted its known telemetry file permission warning outside the project. Tests and device preview were not run.
- Shared display formatter: `app/lib/core/utils/prayer_time_format.dart`; global language setting: `app/lib/core/l10n/language_provider.dart`.
- Validation on 2026-11-23: Dart analysis of the touched Flutter files found no compile errors; info-level lint notices remain. `git diff --check` passed. Tests were not run.

## Flutter API debugging (2026-11-23)

- All Silah backend requests use `ApiService`'s shared Dio client and now print copyable cURL requests, success responses, and error responses in Flutter debug builds via `ApiDebugInterceptor`.
- The same debug interceptor is attached to the separate AlAdhan local prayer-times and AlQuran clients, so current external API calls are visible too. Release builds do not print API diagnostics.
- Authorization, OTP, access/refresh/device tokens, secret/password/API-key/cookie fields, and QR token URL segments are redacted from cURL and response logs. Keep new Dio clients attached to `ApiDebugInterceptor` to preserve coverage.
- Validation on 2026-11-23: Dart analysis of touched networking files found no compile errors; info-level lint notices remain. `git diff --check` passed. Tests were not run.

## Qibla compass behavior (2026-11-23)

- Qibla dial and needle now render directly from the same live heading and bearing; avoid resetting a 0-to-heading animation on every compass event, which made the arrow appear to jump/rotate inaccurately.
- Refresh Qibla reuses the current location and reads the current compass value; it does not force location recalibration when a location is already available or ask the user to rotate the phone to calibrate.

## Member discovery and admin operations (2026-11-23)

- Public member search lists only active, approved masjids and searches name, Tamil name, city, state, and address. QR lookup and join also reject inactive or unapproved masjids.
- The QR scan flow had a busy-state re-entry bug: it marked itself processing before calling a handler that immediately returned. QR lookup now proceeds to the shared join operation without that second guard blocking it.
- Super Admin masjid and user directories now load additional backend pages on scroll; page-number controls were removed. A full-screen, read-only masjid detail view loads live dashboard metrics, saved prayer times, assigned admins, connected members, and map location.
- Masjid discovery waits for at least three characters and one second of typing idle before issuing a server search; stale search responses are ignored.
- Connect with Masjid search now keeps the search form visible while the directory loads, shows responsive full-width result cards with separate location/connect actions, and distinguishes loading/searching/no-results states so returned database results remain visible on narrow screens.
- Public masjid discovery now uses backend pagination (`page`, capped `limit`, `hasMore`) and the Flutter screen loads batches of 20 on scroll. Search, name A–Z/Z–A ordering, and nearest-first ordering are applied by the backend; nearest search uses permissioned device coordinates and only saved masjid coordinates. Public directory responses omit QR secrets. Address/city text is searched through the existing search field. Map links with embedded coordinate patterns can be parsed by `LocationHelper`; short redirect URLs without coordinates still need GPS or explicit coordinates to provide reliable proximity.
- Validation on 2026-11-23: `npm run build` in `backend/` passed. Dart analysis of the three touched Flutter files reported no issues; Dart then logged a telemetry file permission error outside the workspace. `git diff --check` passed. Tests were not run. Deploy the backend change before releasing the Flutter client because the public `/masjids` response now returns a paginated object instead of the previous bare array.

## Admin schedule layout and session refresh (2026-11-23)

- Admin tabs now build only the selected page instead of eagerly laying out all five nested Scaffolds. Prayer rows and solar summaries wrap within narrow screens; special event actions and empty states use responsive layouts. The old five-label bottom bar was replaced with a compact Material NavigationBar.
- Access JWTs expire after 15 minutes. Flutter now refreshes with the stored refresh token after an eligible 401, shares concurrent refresh attempts, persists rotated tokens, and retries the original request once. QR/member masjid join explicitly handles 401 with one refresh-and-retry path so it works even if interceptor handling differs; when the refresh token is rejected, the session is cleared and the user is asked to sign in again. Masjid join errors now propagate to the UI instead of returning null silently.
- Foreground FCM messages publish an in-app floating notice banner with an Open action to the persisted Notices screen, and still attempt the local notification. Notification permission setup runs after login even if an existing FCM token is reused; token generation remains only for the no-cached-token case. Foreground local-notification errors are caught and logged in debug mode.
- Validation after notification UI changes: targeted Dart analysis of `app.dart` and `notification_service.dart` reported no issues; `git diff --check` passed. The analyzer again prints its outside-workspace telemetry permission warning after reporting no issues. Tests were not run.
- Validation on 2026-11-23: targeted Dart analysis reported no errors (only existing info-level lints); `git diff --check` passed. The Dart process prints a telemetry file permission warning after analysis because it cannot update a file outside the workspace. Tests were not run.
- Age was removed from onboarding, user create/register APIs, response DTOs, Prisma model, and member/admin views. The age column was dropped from `public.users` in Supabase using the requested SQL and verified absent through `information_schema` on 2026-11-23. The repeatable SQL is `backend/prisma/manual-schema-updates/2026-11-23-remove-user-age.sql`.
- A live read-only Supabase inspection found 8 masjids: 7 approved and active, 1 approved but inactive (`chennai mas`). All 8 have QR tokens. The inactive record is intentionally omitted by public discovery/join routes. `uniq` exists as an approved, active masjid in the database.
- Supabase health review on 2026-11-24 found 13 public application tables with RLS disabled and `announcement_user_states` with RLS enabled but no policies. The Supabase Data API exposure is a critical security risk. Do not enable RLS broadly without designing policies for the NestJS/Postgres access model; `announcement_user_states` also needs a policy plan. Raise this for owner review.
- Special schedule records now support edit through a masjid-scoped backend `PUT` endpoint, and the admin Prayer & Events screen exposes create/edit actions and a responsive empty state.
- In Admin "Manage Prayer & Events" (Tab 2), when no prayer times exist in the database, only the primary "Create Prayer Schedule" and "Set Date Range Schedule" buttons are displayed (no edit buttons on empty state). Once prayer times are created, the screen switches to displaying the configured timings with the "Edit Schedule" and "Edit Date Range Schedule" actions.
- A 403 response whose backend message is exactly `This masjid is currently inactive` is published through `ApiService.inactiveMasjidEvents`. `AdminDashboardScreen` replaces all admin tabs/navigation with a full-screen inactive notice for the matching masjid; admins with multiple masjids can switch to another assigned masjid or return to the user app. Keep the MasjidRoleGuard protection intact.
- In "Connect with Masjid" directory (`connect_masjid_screen.dart`), clicking Connect now only sets the loading state (`Connecting…` spinner) on the specifically clicked masjid card via `_connectingMasjidId`, preventing other unselected masjid cards from showing loading spinners simultaneously.
- Android background push notifications are configured in `AndroidManifest.xml` with `com.google.firebase.messaging.default_notification_channel_id` mapped to `silah_announcements`, launcher icon metadata, and `VIBRATE`, `WAKE_LOCK`, and `RECEIVE_BOOT_COMPLETED` permissions so incoming push notifications trigger the heads-up notification channel even when the app is in background or killed.
- The Flutter FCM background callback initializes Firebase and handles data-only pushes by showing a local notification on the shared `silah_announcements` channel. For normal notification-plus-data pushes, Android/iOS displays the remote notification itself; the callback intentionally does not create a duplicate. Admin masjid notices default to push delivery unless explicitly disabled, target active registered devices of connected masjid members, and backend logs delivery counts without logging tokens.
- A device receives push only after its active FCM token is registered for a user who belongs to the notice audience and notification permission is allowed. A previous read-only Supabase check found only 3 active Android device registrations across 16 user accounts at that time; account rows without registered app devices cannot receive FCM.
- Follow-up read-only check on 2026-11-23 confirmed 3 active Android registrations still exist. The masjid notice audience can have fewer registered devices than member accounts. This workspace has no `FIREBASE_SERVICE_ACCOUNT_JSON` in `backend/.env`; deployed Vercel variables are not accessible through available tools, so verify Firebase Admin credentials and the `FirebaseService` delivery logs before claiming remote delivery is working.
- Android notification permission status is now printed in Flutter debug logs after the permission request. Remote and local notification icons use `@drawable/ic_stat_silah`, a monochrome status icon.
- Validation for this update: `git diff --check` passed. Backend build is currently blocked by existing Prisma client/schema mismatch errors for `announcementUserState`/`userStates` in `announcements.service.ts` (lines 68, 148, 155, 189, 199); none point to the push-dispatch changes. Flutter analysis could not start because the installed Flutter SDK attempted to write its engine cache outside the workspace and the environment denied it. Tests were not run.

## Flutter UI refinement (2026-11-23)

- Shared UI tokens remain the source of truth in `app/lib/core/constants/app_colors.dart`, `app_spacing.dart`, and `app/lib/core/theme/app_theme.dart`. Preserve the emerald primary, warm gold accent, light neutral surfaces, readable body text, and clear status colors; do not add a second theme or UI package.
- The shared theme now standardizes text roles, input borders, 48 px button targets, low-elevation bordered cards, dialogs, snackbars, and Material 3 navigation. Home and admin surfaces use the theme background instead of separate near-identical hardcoded backgrounds.
- Member Home uses Material `NavigationBar`, a responsive content width, a live Gregorian date, and no static “Live Sync” or fixed Hijri date claim. Prayer time rendering continues to use the shared 12-hour formatter.
- Login, onboarding, Qibla, member notice/Sandha, and Super Admin detail content are constrained on wide viewports. App navigation and interface headings use the saved five-language preference; database-backed notice text and masjid names remain the primary values returned by the backend regardless of app language.
- Super Admin navigation now uses the same Material 3 navigation component as the member/admin app. Keep directory, notice, prayer, member, and finance content sourced from backend APIs; never add fixture records to production flows.
- This pass received source review and Flutter static analysis with no compile errors; existing info-level lints remain. Screens were not captured in a representative in-app fixture, so do not claim rendered visual verification until checked on a safe emulator/app-only screen in compact and wide layouts.
- Updated the shared app palette to the supplied Qibla reference: forest green, warm ivory surfaces, and restrained gold. Replaced repeated primary green/background literals in member Home, masjid/admin, onboarding, and shared app surfaces with the shared palette. The Home layout keeps its live prayer, masjid, and notice data while matching the reference's spacious rounded-card hierarchy.
- Reworked the Qibla view with a responsive compass dial, gold tick marks, bearing/distance summary, turn guidance, location/sensor states, and the existing true-north compass calculations. Empty location/heading states do not display fabricated bearing or alignment values. The Dribbble clip informed card hierarchy and content spacing; the supplied Qibla image sets Silah’s forest/ivory/gold palette.
- Targeted Dart analysis of the touched palette and UI files reported no errors or warnings; info-level lints remain. Dart formatting completed for the palette and Qibla screen. The Dart process emitted an existing telemetry file permission warning outside the workspace. Tests and rendered device preview were not run.

## Member notices and form layout (2026-11-23)

- Member Notices uses authenticated `GET /v1/announcements/my` with a status filter and cursor pagination. It requests 20 notices initially and 20 more near the end of the list; the backend returns `items`, `nextCursor`, and `hasMore` with stable newest-first ordering. Keep unread as the default tab and request the `UNREAD` filter first.
- The Read tab requests only read notices. Per-user mark-read/mark-unread and hide actions use the existing persisted announcement-user-state endpoints, so hiding a notice affects only that user. Masjid and broadcast notices are combined from this user-scoped backend query, which excludes notices outside their memberships and audience.
- The admin New Notice entry is a full-screen form with only Heading and Message. Saving still creates a database-backed masjid announcement and requests push dispatch; it sends no Tamil title/body fields. New create forms should use keyboard-safe scrolling, a bottom action area above the keyboard, and visible spacing between fields.
- Added visible vertical gaps to admin/super-admin creation dialogs and increased shared input padding. Existing short forms remain scrollable dialogs; retain `SingleChildScrollView` around longer dialog forms and use a full-screen route for forms that need an always-visible bottom action.
- Validation on 2026-11-23: targeted Dart analysis of touched files reported no errors or warnings; info-level lints remain. `git diff --check` passed. Nest backend build passed after regenerating the local Prisma client from the existing schema; no database migration or data change was made. Tests and rendered device preview were not run. Dart formatting emitted the known telemetry file permission warning outside the workspace after formatting completed.

## Working conventions

- Preserve unrelated user edits already present in the working tree.
- Do not run tests unless the user asks for testing or verification. Static analysis/build checks may be used when needed to validate code changes.
- Update this guide after completing a feature or changing the status above.

## Responsive overflow fixes (2026-11-24)

- The Home Asr calculation dialog keeps its option labels inside the dialog width; the prayer header stacks the method selector on narrow content widths and truncates long dates/method labels safely.
- The My Masjids bottom-sheet title shares available width with its close button and wraps to two lines. Active masjid city labels are constrained, and the active/local status row can wrap.
- Masjid search result actions and Sandha summary heading/status use wrapping layouts on narrow screens rather than fixed single-line rows.
- Onboarding section headings now share available width with their icons, allowing long labels to wrap on compact windows.
- Check new `Row` children that contain user/backend text: use `Expanded`/`Flexible`, max lines with ellipsis, or `Wrap` where actions need to move onto a second line. Preserve system text scaling; do not fix overflow by clipping the whole screen or reducing accessibility text size.
- `git diff --check` passed. Full app Dart analysis completed with no compile errors; existing info-level lints remain. The analyzer emitted its existing telemetry file permission warning outside the project. No tests or device preview were run.

## Manage Prayer & Events blank screen recovery (2026-11-24)

- The affected view is the Admin `Manage Prayer & Events` screen, not the dashboard Home page. Its actual Flutter implementation is `_buildPrayerTimesTab()` in `admin_dashboard_screen.dart`.
- The prior implementation only requested today's row and waited for dashboard, notice, member, and masjid requests before rendering. It did not implement the month calendar/two inner tabs described below, so saved rows on other dates could not appear and slow unrelated requests could delay the whole screen.
- The screen now loads saved prayer and Ramadan rows for the visible month through the existing backend APIs, marks saved dates in a calendar, selects a date to display its persisted prayer row, and separates `Prayers` from `Events`. The Events tab shows fasting times and special schedules for the selected date, with database-backed create/edit flows.
- Calendar range selection is tap-start then tap-end across month navigation. Prayer ranges go to the existing transactional prayer range API (up to 31 days); Events ranges let admins choose a special prayer/event or per-day fasting times. Ramadan day rows are persisted through the existing `ramadan_day_schedules` API/table.
- Follow-up root cause from the existing-data-only blank report: the month query could find a saved row, then the later single-day query returning `null` overwrote that row in Flutter state. Preserve the month row when the single-day endpoint has no result; never let this race replace a configured day with the empty/create state.
- Hot-restart video follow-up: the dashboard and Prayer screen shared `_isLoading`; clearing it as soon as the masjid ID was known made Home briefly show `Create Your Prayer Schedule` before saved data arrived. Keep Home behind its data load, let the Prayer screen use its own month-load indicator, and keep separate current-day dashboard data from the calendar's selected-day data.
- Fixed `BoxConstraints forces an infinite width` and `sliver_multi_box_adaptor.dart: 'child.hasSize': is not true`: `ElevatedButtonThemeData` in `app_theme.dart` had `minimumSize: const Size.fromHeight(48)`, causing `minWidth` to be `double.infinity` on any `ElevatedButton` placed inside a `Row` or unconstrained flex. Changed to `minimumSize: const Size(48, 48)` and constrained `ElevatedButton.icon` in `admin_dashboard_screen.dart`.
- Fixed `assembleRelease` APK lookup error in `app/android/app/build.gradle.kts`: Flutter tooling expects `build/app/outputs/flutter-apk/app-release.apk`. Added `copyReleaseApk` task to preserve `app-release.apk` for Flutter CLI tools while `copySilahApk` copies `Silah.apk` for distribution. Both now exist side-by-side.
- App-wide Islamic wording integration (2026-11-24):
  - Replaced "Welcome" / "வணக்கம்" with "Assalamu Alaikum wa Rahmatullah" / "அஸ்ஸலாமு அலைக்கும் வரஹ்மத்துல்லாஹ்" in `otp_login_screen.dart` and `language_provider.dart` across all 5 supported languages.
  - Startup Splash Screen (`AppStartupGate` in `app.dart`): Displays the app logo with Arabic calligraphy `بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ` ("Bismillahir Rahmanir Raheem") and emerald/gold circular loading indicator.
  - Success feedback & notifications: Appended "Alhamdulillah!" ("அல்ஹம்துலில்லாஹ்!") to successful actions (prayer timings created/updated, special events saved, sandha payment recorded, sandha member assigned, sandha settings saved, and masjid joined).
- The calendar starts loading as soon as the admin masjid ID is known; unrelated admin overview/notices/members requests no longer hold the prayer screen behind its initial loading state. It shows loading, retryable request errors, or a create action only after a successful empty response.
- Device log follow-up: `Manage Prayer & Events` now resolves a finite available width with `LayoutBuilder` and pins the vertical list to that width. This prevents nested tab/scaffold constraints from passing infinite width into its button/card children, which caused `BoxConstraints forces an infinite width` followed by the sliver `child.hasSize` assertion. The Android `avc: denied ioctl /proc/fas/render` lines are unrelated vendor diagnostics; the Flutter layout exception is the actionable failure.
- Prayer schedule editing now defaults its start date to the selected/current day and requires calendar pickers for dates and clock pickers for times. Admins can choose an end date or turn on `No end date`; open-ended schedules stay active until a newer schedule replaces them. The backend reads period schedules as fallback for exact date/month reads, while newer per-day edits remain authoritative. Database table `prayer_schedule_periods` is defined in Prisma and `backend/prisma/manual-schema-updates/2026-11-24-prayer-schedule-periods.sql`; the table was applied to Supabase project `silah-db` with RLS enabled and direct anon/authenticated grants revoked.
- The range DTO uses `startDate` and optional `endDate`; do not include the old single-day `date` field in calls to `POST /prayer-times/range`, because the global Nest validation pipe rejects unknown properties.
- Single Jamaah edits use the selected calendar date. If that day's saved values come from a schedule period, the single-date API merges the requested field into the applicable period so one prayer can be changed without resending all five times; individual explicit-day rows remain individual overrides.
- Members now see backend-backed masjid events on Home and can open the Events screen to browse all event records and view their date, time, and notes. Local prayer mode falls back to the user's primary connected masjid for this event list.
- Global input rule: all date inputs use a calendar picker and all time inputs use a clock picker; never require typing date/time values. Preserve ISO dates and backend time formats when saving.
- Validation: Dart formatting and targeted analysis completed with no compile errors (info-level lint notices only); `git diff --check` passed. Tests and rendered device preview were not run. The analyzer still prints its environment telemetry-file permission warning after completing.

## App Icon, Media Notices & Auto-Refresh Status (2026-11-24)

- App Icons & Assets: User's updated `app/asset/logo.png` (1254x1254) has been processed and deployed across Android launcher mipmaps (mdpi, hdpi, xhdpi, xxhdpi, xxxhdpi), Android notification status bar icon (`ic_stat_silah.png`), iOS AppIcon catalog (`AppIcon.appiconset` 20x20 through 1024x1024), Web favicon & PWA icons (192, 512, maskable), and `app/asset/logo.jpg`.
- Rich Notice Creation (`NoticeEditorScreen`): Admin can provide Heading and Description, attach an image from camera or gallery (`image_picker`), and record a voice message with a live timer and playback preview (`record: ^7.2.0`, `just_audio`). Media is uploaded directly via `POST /v1/uploads` into public Supabase Storage bucket `silah-media`, and `imageUrl`, `audioUrl`, and `audioDuration` are saved to the PostgreSQL `announcements` table via `announcements.service.ts`.
- Member Notices & Playback (`announcements_screen.dart`): Fixed contrast on tabs (white label on forest green header). Each notice card renders image thumbnails with full-screen preview on tap, and in-card audio player with seek slider, duration formatting, and an Auto-play toggle switch. Marking as read immediately updates UI, and switching back to the Notices tab in `home_screen.dart` refreshes the list to keep read/unread tabs synchronized.
- Validation: Backend build passed (`nest build` 0 errors). Dart formatting and `git diff --check` passed.
- Fixed Android Gradle build task dependency: replaced eager `tasks.named("assembleRelease")` with lazy `tasks.matching { it.name == "assembleRelease" }.configureEach` in `app/android/app/build.gradle.kts` so `flutter run --debug` does not fail looking for release tasks.
- Resolved Android duplicate resource collision by removing redundant `res/drawable/ic_stat_silah.png`, retaining the vector `ic_stat_silah.xml` for status bar notifications.

## App name and APK output (2026-11-24)

- The Android launcher label, iOS display name, and web app title are `Silah`. Keep the Dart package name and Android application ID `com.finytive.silah` unchanged so imports, Firebase setup, and installed app identity remain stable.
- `:app:assembleRelease` keeps Flutter's standard artifact and copies the release APK to `app/build/app/outputs/flutter-apk/Silah.apk` for sharing.

## Sandha UPI payment and receipt review (2026-11-24)

- Admins manage the monthly Sandha plan and payment destination from Members → Sandha Management. Plans store their monthly amount, UPI ID, payee name, and optional admin contact phone in `sandha_plans`; phone is contact information and is not treated as a UPI address.
- Member Sandha uses a `upi://pay` link with the saved VPA, payee, remaining monthly amount, INR currency, and month note. Android manifest declares the `upi` query scheme. Returning from the UPI app is not proof of payment; members separately upload a screenshot.
- Receipt screenshots are validated as JPG/PNG/WEBP (8 MB max), stored in the private Supabase Storage bucket `silah-private`, and referenced by object path in `sandha_payments.proof_path`. The API returns one-hour signed viewing URLs only in authenticated, masjid-scoped member/admin reads. Do not move these files into public `silah-media`.
- Submitted screenshots create `PENDING` payment rows. Admin/Finance roles can view month-filtered history, inspect the private receipt, and approve to `PAID` or reject to `REJECTED`; the reviewer and verification time are persisted. Admin history is paginated at 20 items and loads more on scroll with expected, collected, outstanding, and pending-proof summaries.
- Live database migration is `backend/prisma/manual-schema-updates/2026-11-24-sandha-upi-payment-proofs.sql`. Applied to Supabase project `eojasudtbpgwwtivcvbs` on 2026-11-24; verified plan/payment columns, `REJECTED`, and private bucket (`public=false`). No demo payment rows were inserted. UPI app intent does not independently confirm bank settlement; screenshots require admin review unless a payment gateway is added later.
- Backend `npm run build` passed. Targeted Dart analysis reported no compile errors (only info-level lints); the local Flutter launcher could not update its SDK cache outside the writable project, so analysis ran through the bundled Dart SDK. `git diff --check` passed. Tests and device preview were not run.

## Masjid-specific prayer schedule integrity (2026-11-24)

- The prayer-times `/today` endpoint returns only the row for the requested calendar date. It must never fall back to the latest date in that masjid, because that makes an old schedule look newly configured for today.
- Flutter sends the device's local calendar date to `/today`, avoiding a server UTC date mismatch for users in other time zones.
- Admin login passes the masjid ID/name from the authenticated `adminRoles` record into `AdminDashboardScreen`. The admin dashboard no longer falls back to the first ordinary membership; only an assigned admin masjid can be managed.
- Cached member prayer rows are no longer hydrated or displayed; the previous local prayer-row cache is deleted on startup. The selected masjid ID may persist, but its date-specific schedule is fetched from the backend before display. Switching masjids clears the previous times and countdown immediately.
- The Prayer & Events tab keeps the create-schedule and date-range actions visible when that masjid has no saved schedule. Once the backend returns saved timings, it exposes edit actions. Never add placeholder prayer values to make the screen look populated.
- The Prayer & Events empty-state card and its heading are live widgets; keep the card wrapper intact so the action buttons and explanatory text render.
- Prayer-time lookup errors must remain distinct from a successful response with `data: null`: show a retry/error state for request failures and show the create-schedule action only after a successful empty response.
- Validation on 2026-11-24: backend `nest build` passed. Targeted Dart analysis found no compile errors (only existing info-level lints); the installed SDK emitted its usual analytics file permission warning after analysis. `git diff --check` passed after whitespace cleanup. Tests and device preview were not run.
- Removed confirmed legacy seed fixtures from Supabase project `silah-db`: the old repository seed script created `Jamia Masjid` and `Madina Masjid`, their placeholder prayer row, demo admin/member accounts, and linked sample announcement/Sandha data. Deleted only those verified fixture records and their dependencies. Post-delete query confirmed 0 matching masjids, prayer rows, and demo accounts; 9 masjids and 6 prayer rows remain. Other rows are not identified by the historical seed and were preserved.
- Startup no longer hydrates cached masjid prayer rows; it revalidates the selected masjid and fetches that local calendar day's database row before displaying timings. Changing masjids clears times/countdown immediately, and API failures clear stale values. Admin dashboard and Prayer & Events now show retryable load errors rather than a blank screen or a false “no schedule” state.

## Prayer & Events month calendar and fasting schedules (2026-11-24)

- Prayer & Events now loads the selected masjid's full saved month from `GET /v1/masjids/:id/prayer-times/schedule`, and marks saved days in a date calendar. Selecting a date shows that date's persisted prayer rows and create/edit controls. Home's current-day row and the management screen use the same masjid and `prayer_times` data; the screen must never fill absent dates with generated sample timings.
- Single-day create/edit and the existing range form persist through the prayer-times API. Range writes are limited to 31 days and upsert transactionally; all five Jamaah times are required. The range screen supports each date's shared Adhan/Jamaah values and optional sunrise/sunset/Jummah.
- Added `ramadan_day_schedules` for one saved Sehri end and Iftar time per masjid/date, plus optional notes. `GET /v1/masjids/:id/prayer-times/ramadan?year=&month=` reads a month; the ADMIN-guarded `PUT .../ramadan` upserts 1–31 selected days. Flutter shows fasting markers and create/edit controls alongside prayer dates. The SQL is tracked at `backend/prisma/manual-schema-updates/2026-11-24-add-ramadan-day-schedules.sql`; the live table was created empty and contains no mock rows.
- Special prayer schedules remain in the existing `special_schedules` table and are shown in the same screen; the calendar marks their date ranges. Ramadan fasting is stored separately from special prayer events. Taraweeh or other special prayers can use a single date or a date range.
- Database check for the signed-in admin's `sunnath` masjid confirmed a persisted `2026-11-24` prayer row, with the five Jamaah values stored as `12:00`. Do not replace these real user-entered values; selecting that day must display the saved row. The fasting schedule table currently has zero rows, so its empty state is correct until an admin saves real times.
- Validation: NestJS build passed. Targeted Dart analysis reported no compile errors; remaining diagnostics are existing/info-level lints plus analyzer warnings in the existing prayer card section. `git diff --check` passed. Tests and rendered device preview were not run. The Dart process emits a permission warning when it tries to update telemetry outside the workspace.
- Security follow-up: Supabase reports RLS enabled on `ramadan_day_schedules` with zero policies. The NestJS backend uses its database connection, but any direct Supabase Data API access would be denied; review and define least-privilege policies before exposing this table through Supabase client access. Existing public tables also have broader RLS advisories; do not enable blanket policies without reviewing the NestJS access model.

## Prayer & Events two-tab calendar workflow (2026-11-24)

- Admin Manage Prayer & Events now has two inner tabs: `Prayers` and `Events`. Both show the month calendar and use month arrows for history; no date dropdown is used.
- Date-range entry starts from a `Select date range` action. Tap a start date and then an end date directly on the visible calendar; the form opens with that range. Changing months while choosing a range is supported. Tap the same date twice for a one-day range. Prayer and Ramadan ranges are capped at 31 days; special prayer/event ranges at 366 days.
- The Prayers tab shows persisted daily timings for the selected date or a create empty state. Existing rows are colored by their saved timing set; selecting a day shows the real row and edit action. Bulk create/edit still writes each date through the existing prayer-times backend range upsert and `prayer_times` rows.
- The Events tab shows Ramadan fasting times for the selected date, and only special events active on that selected date. Ramadan date ranges save one row per day (`sehriEnd`, `iftarTime`, optional notes) through `PUT /v1/masjids/:id/prayer-times/ramadan`; event dates and times continue through existing masjid-scoped special-schedule create/update/delete APIs and `special_schedules`. Month navigation provides history without rendering the full history as a long list.
- Each selected date range is rendered directly in calendar cells with distinct color groups; Ramadan and special event markers remain distinguishable if their dates overlap. Eid can be created as a single-day special prayer; Taraweeh and other events may cover ranges.
- This UI pass reused the existing API/schema work above; it added no fixture data or new database schema. Validation: targeted Dart analysis reported no compile errors (existing info-level lints only); `git diff --check` passed. Backend code was unchanged in this UI pass; its build had passed in the preceding prayer schedule work. No tests or device preview were run. Dart may still emit the telemetry file permission warning outside the workspace.

## Super Admin Masjid Directory filters (2026-11-24)

- Masjid Directory continues to request 20 rows per page and append the next backend page as the list scrolls. Search, activity state, approval state, creation-date range, and sort options are server-side query parameters; stale in-flight page results are discarded after a filter change.
- Filters include activity (`All activity`, `Active`, `Stopped`), approval (`Any approval`, `Approved`, `Pending`, `Rejected`), newest/oldest creation date, name A–Z/Z–A, and a creation date range. The API endpoint is `GET /v1/masjids/admin/directory`; backend filtering happens before count and pagination.
- Removed pause/play activation controls from Masjid Directory. Approval state uses compact approved/pending/rejected icons with tap/tooltip descriptions. Active/stopped remains a small status dot with a tooltip, and the masjid name may wrap to two lines for readability. Keep database data and detail navigation intact.
- Masjid create form asks only for the primary name; legacy `nameTa` is still displayed when returned but not requested on create.
- Validation on 2026-11-24: NestJS build passed; targeted Dart analysis reported no compile errors (info lints only); `git diff --check` passed. Tests and rendered device preview were not run. Dart reports the existing telemetry file permission warning outside the workspace.
- Post-cleanup Supabase review: 13 public tables still have RLS disabled, and `announcement_user_states` has RLS enabled without policies. Do not change this without an authorization policy design for the NestJS database access path.

## Adhan alarms, Quran menu, and notice form follow-up (2026-11-24)

- The Home Alert control now enables or disables five daily device-side Adhan reminders using the currently selected live prayer-time map (masjid schedule or local prayer API). Stable notification IDs replace prior alarms, the enabled choice is saved on-device, and changed prayer times reschedule the alarms. Android exact-alarm permission, reboot rescheduling receivers, local timezone lookup, and the user's `app/asset/azan1.mp3` Android notification sound are configured. This uses the existing prayer data; no example schedule was added.
- The Home three-dot menu opens the existing Quran reader, which fetches live surah/ayah data from AlQuran Cloud through the debug-logged Dio client.
- Special schedule create/edit now asks for the primary event title only and omits `titleTa` from its write payload. Do not remove legacy translated columns or backend read support unless separately requested.
- The New Notice screen must visibly collect a heading and message, with the message required, before optional image/voice attachments. The existing `POST /v1/uploads` and Supabase Storage flow saves attachment URLs to the database-backed announcement; the member notice card previews images and provides a user-controlled auto-play toggle for voice messages. Existing Prisma columns `imageUrl`, `audioUrl`, and `audioDuration` are already in place, so this work adds no schema migration.
- Validation on 2026-11-24: targeted Dart analysis reported no compile errors; existing info-level lint notices remain. `git diff --check` passed. The Dart tool also printed its existing telemetry-file permission warning outside the workspace. Tests and Android device alarm playback were not run.

## Self-service masjid approval handoff (2026-11-24)

- Self-service masjid registration creates an inactive `PENDING` record. It must remain unavailable in public discovery and the requester must remain a normal member until a Super Admin approves it. The Super Admin request screen already provides explicit Approve and Reject actions.
- Approval assigns the requester the masjid ADMIN role and primary membership, then attempts an FCM push to that user's active registered devices (`MASJID_ADMIN_APPROVED`, with the masjid ID). Push is best-effort; database approval stands if FCM delivery fails. Check the logged recipient/delivery counts and deployed Firebase Admin credentials when diagnosing missing pushes.
- After an applicant submits a pending request, the app now tells them it is awaiting review and routes them to normal Home. Opening the approval push refreshes `/auth/me` and routes directly to that masjid's Admin dashboard. A fresh login or app restart also refreshes the profile and routes approved admins from the backend role. Profile settings in the member app and the Admin settings tab expose the existing switch back to the User app.
- Validation on 2026-11-24: `npm run build` in `backend/` passed. Targeted Dart analysis of `app.dart`, `onboarding_screen.dart`, and `home_screen.dart` reported no compile errors; existing info-level lint notices remain. `git diff --check` passed. Tests were not run. Production push delivery still depends on Firebase Admin credentials and the requester having an active registered FCM device.

## Multipart media upload debug fix (2026-11-24)

- Dio `FormData` must bypass JSON encoding in `ApiDebugInterceptor`; multipart logs now render form fields and a filename placeholder without serializing file bytes or printing the device-local path. Do not set an explicit bare `Content-Type` header for multipart cURL output; let curl/Dio add the boundary.
- `ApiService.uploadFile` sets `Options(contentType: Headers.multipartFormDataContentType)` and lets Dio generate the multipart boundary. Backend `POST /v1/uploads` already accepts the `file` multipart field and stores it in Supabase Storage; the reported failure occurred in Flutter request logging before reaching the backend.
- Validation on 2026-11-24: targeted Dart analysis of networking, onboarding, and Home files reported no compile errors; `git diff --check` passed. Tests and a device upload were not run.

## Super Admin approval-request layout (2026-11-24)

- The Super Admin dashboard now builds only its selected tab; do not place all nested tab Scaffolds in an `IndexedStack` when each tab owns scrollable lists. This prevents offstage list children from receiving invalid layout constraints and reduces unnecessary work.
- Pending masjid request cards wrap applicant details and approve/reject actions on compact widths. The request screen filters server-side by Waiting for approval, Approved, Rejected, or All, and loads pages as the admin scrolls. Keep long address/applicant text bounded and wrapping so scrolling the approval list cannot leave an unlaid-out sliver child.
- The pasted device trace showed HTTP 200 for both `/masjids/admin/directory` (11 records, mixed statuses) and `/masjids/requests/pending`; those responses identify a Flutter layout failure rather than an API failure. `listAdminDirectory` supports the approval-status filters and returns the creator's name/phone for each request card.
- Validation on 2026-11-24: `npm run build` in `backend/` passed. Targeted Dart analysis of `super_admin_dashboard_screen.dart` reported no compile errors; `git diff --check` passed. No device screenshot or tests were run.

## Centralized Frontend Error Handling (2026-11-24)

- Introduced `ApiException` and `ApiService.getErrorMessage(e)` in `app/lib/core/network/api_service.dart`.
- The helper automatically unwraps backend error structures (`error.message`, `message` array or string), network timeouts, status codes (401, 403, 404, 500), and custom exception messages.
- Replaced raw Dio exception logging and `Failed: $e` string interpolations across `onboarding_screen.dart`, `otp_login_screen.dart`, `connect_masjid_screen.dart`, `admin_dashboard_screen.dart`, and `super_admin_dashboard_screen.dart` with `ApiService.getErrorMessage(e)`.
- Backend validation and duplicate messages (e.g., `Duplicate Masjid Detected: "..." is already registered within ~100 meters...`) now render cleanly in frontend error banners and SnackBars without technical DioException prefixes.

## Background Notification Voice Reading (TTS) (2026-11-24)

- Implemented native `TtsManager` (`app/android/app/src/main/kotlin/com/finytive/silah/TtsManager.kt`) utilizing Android's native `TextToSpeech` engine. Detects Tamil Unicode ranges (`0x0B80..0x0BFF`) to speak in `ta-IN` or defaults to the device's locale / English.
- Created `SilahFirebaseMessagingService` extending `FlutterFirebaseMessagingService` with priority 1000 in `AndroidManifest.xml` so background and incoming push notifications invoke `TtsManager.speak(...)` immediately on reception.
- Added `silah/tts` MethodChannel to `MainActivity.kt` and wired `NotificationService.speakHeading` in `app/lib/core/services/notification_service.dart` across `firebaseMessagingBackgroundHandler` and `FirebaseMessaging.onMessage`.
- Updated `backend/src/common/firebase/firebase.service.ts` to ensure `title` and `body` are always mirrored in the `data` payload so the notification heading is accessible in all Android delivery states.
- Added `com.google.firebase:firebase-messaging:24.1.0` directly to `app/android/app/build.gradle.kts` dependencies and set `compileSdk = flutter.compileSdkVersion` so `SilahFirebaseMessagingService` compiles with full access to Android Firebase types.
- Fixed syntax error in `home_screen.dart`: cleaned up commented code, stray closing brace, and missing reference in `_buildPrayerTimingsHeader()`.
- Fixed `_buildTopAppBar()` in `home_screen.dart`: restored drawer menu `IconButton` on `leading` and moved Holy Quran `PopupMenuButton<String>` to `actions`.
- Removed 3-dots `PopupMenuButton` completely from `_buildTopAppBar()` as requested; Holy Quran is accessible exclusively from the top-left Menu icon via Side Nav (Drawer).
- Fixed drawer opening from nested Scaffold: configured `_scaffoldKey` and passed `drawer: _buildDrawer()` to the inner home Scaffolds so the 3-line menu icon reliably opens the Side Nav containing Holy Quran.
- Redesigned "Connect with Masjid" directory layout: eliminated bloated dead space by making the top search header compact (~115px instead of ~250px), reducing search field and sort row padding, and redesigning masjid cards to ~88px height (compact 38x38 icon, single-line text with inline distance badge, and right-aligned 32px action buttons). 4+ masjids now fit on screen comfortably.
- Modern Profile Screen Design for All 3 Roles: created interactive UI artifact `profile_screens_3_roles.html` demonstrating clean, modern profiles for Member, Masjid Admin, and Super Admin with role switching and bilingual (English/Tamil) support.
- Redesigned "Masjid Approval Requests" (Super Admin Tab 2): made the top status filter dropdown compact, removed bloated dividers and gaps, and redesigned request cards to ~125px height (compact 36x36 mosque icon, single-line location/applicant rows, and side-by-side 32px Reject/Approve action buttons aligned to the right without wrapping). 3 to 4 requests now fit comfortably on screen.

## Fullscreen Masjid Invite QR with PDF Export, Print & WhatsApp Sharing (2026-11-24)

- Created dedicated full-screen screen `MasjidInviteQrScreen` (`app/lib/features/admin/presentation/screens/masjid_qr_screen.dart`).
- Fullscreen QR: Tapping the QR card, the top bar QR button, or "Fullscreen QR & Options" in Admin Dashboard now opens a dedicated, high-resolution full-screen view with the Masjid Name, Tamil name, city/address, large crisp QR code, and token with copy action.
- Print Option: Integrated `printing` and `pdf` packages. Clicking **Print** invokes `Printing.layoutPdf` to open the native device Print Dialog (AirPrint / Android Print Service) with page preview and printer selection.
- Export as PDF: Formats an A4 document with the Silah banner, Masjid title, location, high-resolution vector QR code, join token, and member onboarding instructions, allowing immediate saving or document sharing via `Printing.sharePdf`.
- WhatsApp Share: Generates a pre-composed WhatsApp invite message with the Masjid title, token, and Silah download link, launching `whatsapp://send` directly or falling back to Web WhatsApp / system share sheet.
- Added `pdf: ^3.13.1`, `printing: ^5.15.1`, and `share_plus: ^12.0.2` to `app/pubspec.yaml`. Both Dart analysis and `git diff --check` passed cleanly.

## Qibla Screen Box Heights & App-Wide Portrait Mode Enforcement (2026-11-24)

- Reduced Qibla Box Heights:
  - `_QiblaSummaryCard` (white card): reduced padding to `14x10`, mosque container to `44x44`, bearing text from 34px to 26px, and bottom gap to 8px. Height reduced from ~155px to ~95px (~38% reduction).
  - `_QiblaTurnCard` (green card): reduced padding to `14x10`, turn icon container to `32x32`, tightened alignment bar and helper text. Height reduced from ~150px to ~100px (~33% reduction).
  - Reduced gap between summary and turn cards from 14px to 8px, giving more vertical breathing room to the Qibla compass dial on standard screens.
- App-Wide Portrait Mode Locking:
  - Disallowed landscape rotation across the entire app.
  - Added `SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp, DeviceOrientation.portraitDown])` in `main.dart`.
  - Configured `android:screenOrientation="portrait"` on `MainActivity` in `AndroidManifest.xml`.
  - Removed `UIInterfaceOrientationLandscapeLeft` and `UIInterfaceOrientationLandscapeRight` from iOS `Info.plist`.

## Admin Navigation Bar Labels (2026-11-24)

- Configured `labelBehavior: NavigationDestinationLabelBehavior.alwaysShow` globally in `AppTheme.navigationBarTheme` (`app/lib/core/theme/app_theme.dart`) and specifically in `SuperAdminDashboardScreen` and `AdminDashboardScreen`.
- Set navigation bar height to `68px` with compact `11px` typography (`FontWeight.w700` selected, `FontWeight.w500` unselected) so that all 6 destinations (`Overview`, `Masjids`, `Requests`, `Notices`, `Users`, `Profile`) fit cleanly across all screen sizes without text clipping or hiding unselected tab labels.

## App Logo & Launcher Icons (2026-11-24)

- Generated high-resolution Android launcher icons across all densities (`mipmap-mdpi`, `mipmap-hdpi`, `mipmap-xhdpi`, `mipmap-xxhdpi`, `mipmap-xxxhdpi`), supporting both `ic_launcher.png` and `ic_launcher_round.png`.
- Generated complete iOS `AppIcon.appiconset` suite (20x20, 29x29, 40x40, 60x60, 76x76, 83.5x83.5, and 1024x1024 marketing icon) from `app/asset/logo.png`.
- Configured `android:roundIcon="@mipmap/ic_launcher_round"` in `AndroidManifest.xml`.
- Replaced generic placeholder `CircleAvatar(child: Icon(Icons.mosque))` in `otp_login_screen.dart` with high-resolution `asset/logo.png` inside rounded container with elevation.

## Prayer Adhan Alarm Timezone Fix (2026-11-24)

- Root cause: When scheduling alarms with `zonedSchedule`, `_setLocalTimezone()` previously fell back to creating a dummy location `tz.Location('device-local', ...)`. `FlutterLocalNotificationsPlugin.java` called `java.time.ZoneId.of("device-local")` which failed with `ZoneRulesException: Unknown time-zone ID: device-local`.
- Resolution: `_setLocalTimezone()` in `notification_service.dart` now:
  1. Queries Android's `java.time.ZoneId.systemDefault().id` via `silah/device` channel.
  2. Maps common abbreviations (e.g. `IST` or `Asia/Calcutta`) to `Asia/Kolkata`.
  3. Matches the device's UTC offset against registered IANA locations in `tz.timeZoneDatabase.locations` (defaulting Indian offset +5:30 to `Asia/Kolkata`).
  4. Always guarantees a valid IANA timezone string (with safe fallback to `UTC`), completely eliminating the `device-local` exception.

## Sandha Management Module & Settings (2026-11-24)

- **Dedicated Sandha Settings in Admin Settings**:
  - Added "Sandha Settings" tile inside Admin Dashboard -> Tab 5 (Settings & Profile), opening `SandhaSettingsScreen`.
  - Allows masjid admins to configure the Sandha subscription plan: Plan Name, Monthly Amount (₹), Frequency (Monthly, Quarterly, Yearly), UPI ID, Payee Name, Contact Phone, and Description.
  - Connected to backend endpoints `POST /v1/masjids/:masjidId/sandha/plans` and `PUT /v1/masjids/:masjidId/sandha/plans/:planId`.
- **Top-Level Sandha Tab in Admin Navigation**:
  - Added dedicated "Sandha" (`சந்தா`) destination (Tab 2) in the Admin Dashboard bottom navigation bar (`Icons.payments_outlined`).
  - Embeds `SandhaManagementScreen`, providing comprehensive monthly metrics and tabs.
- **Assigned Members Only (Selective Enrollment)**:
  - Sandha is not billed to every masjid user; it is only assigned to enrolled members (e.g., household heads/subscribers).
  - Admin can assign members via "+ Assign Member":
    - Option 1: Pick from connected masjid members (fetches memberships from `GET /v1/masjids/:masjidId/members` with search).
    - Option 2: Enter Member Name & Mobile Number manually.
    - Persists via `POST /v1/masjids/:masjidId/sandha/plans/:planId/members` (auto-links to registered user ID if user exists).
  - Backend added `GET /v1/masjids/:masjidId/sandha/members` and `DELETE /v1/masjids/:masjidId/sandha/members/:memberId`.
  - Shows assigned members list with status badges (`PAID`, `PARTIAL`, `DUE`, `UNDER REVIEW`), remaining balance, and direct actions:
    - **Record Payment**: Admins can record Cash, UPI, or Bank Transfer payments for the selected month via `POST /v1/masjids/:masjidId/sandha/payments`.
    - **Remove Member**: Unenrolls member from Sandha subscription.
- **Collection History & Verification**:
  - Tab 2 displays full payment history for the selected month with status filter (`ALL`, `PAID`, `PENDING REVIEW`, `REJECTED`).
  - View member-uploaded UPI screenshot proofs in full-screen preview.
  - Approve or Reject pending proofs directly via `PUT /v1/masjids/:masjidId/sandha/payments/:paymentId/review`.
- **Validation**:
  - Backend `npm run build` compiled cleanly.
  - Flutter analysis on `sandha_management_screen.dart`, `sandha_settings_screen.dart`, `admin_dashboard_screen.dart`, and `api_service.dart` passed with 0 errors.
  - `git diff --check` passed with 0 formatting issues.

## Persistent Active Masjid Selection on App Reopen (2026-11-24)

- Member Home / Prayer Times Provider (`prayer_times_provider.dart`):
  - Fixed selection regression on cold restart: `cachedIsJoined ? cachedId : null` now takes priority over `primaryId` / `memberships.first`. Previously, `memberships.first` overrode the user's manual selection on every app restart.
  - Immediate persistence: `switchMasjid` and `refreshFromBackend` now immediately write the active masjid into `_storage` (`_cachedMasjidKey`) regardless of whether today's prayer times are already generated or null.
- Admin Dashboard (`admin_dashboard_screen.dart`):
  - Added persistence for active admin masjid: uses `last_selected_admin_masjid_id` and `last_selected_admin_masjid_name` in `FlutterSecureStorage`.
  - When opening the admin portal on app restart, the previously selected admin masjid is checked against the user's admin roles and restored automatically instead of always defaulting to `adminRoles.first`.
  - Added `_showSwitchAdminMasjidSheet()` and interactive AppBar dropdown/swap action allowing multi-masjid admins to switch active masjids seamlessly. Selection is saved immediately.

## Android Play Store Release Keystore & Build Configuration (2026-11-24)

- **Release Keystore**:
  - Generated PKCS12 release keystore at `app/android/app/upload-keystore.jks` with alias `silah_upload_key` valid for 10,000 days.
  - Keystore passwords configured as `Finytive@123` (`storePassword` and `keyPassword`).
  - Added `app/android/key.properties` for local signing and provided `app/android/key.properties.example` template.
  - Ensured `key.properties`, `**/*.keystore`, and `**/*.jks` are strictly excluded from version control in `.gitignore` and `app/android/.gitignore`.
- **Gradle Signing Configuration**:
  - Updated `app/android/app/build.gradle.kts` to dynamically read `key.properties` from `rootProject.file("key.properties")`.
  - Configured `signingConfigs.create("release")` and attached it to `buildTypes.release` with graceful fallback to `debug` if `key.properties` or keystore file is absent.
- **Verification & Build**:
  - Ran `flutter build appbundle --release`.
  - Successfully produced verified release Android App Bundle at `app/build/app/outputs/bundle/release/app-release.aab` (77.1 MB), signed with the `silah_upload_key` certificate.

## Super Admin Web Portal (2026-11-24)

- Added `web/`, a responsive static Super Admin portal intended for Vercel deployment with the project root set to `web`. It has no dependency install or build step; see `web/README.md` for setup.
- Portal data and mutations use the existing authenticated NestJS APIs: OTP sign-in and Super Admin profile verification, dashboard metrics, masjid approvals and paginated directory, user management, and global broadcasts. No mock or hardcoded business records are used.
- Masjid and user directories request 20 records per page and fetch more while scrolling. Masjid filters (activity, approval, created-date range, and sort) are passed to the backend. Date fields use native calendar inputs.
- JWTs are held in browser `sessionStorage` only for the current tab. Do not add tokens or secrets to source control or browser logs. `web/config.js` contains the public API base URL and may be changed for another deployment environment.
- Vercel requires root directory `web`, framework preset `Other`, no build command, and output directory `.`. Confirm the chosen backend's CORS policy permits the portal origin if deployment CORS is restricted.
- Validation for this addition: JavaScript syntax check and `git diff --check` passed. No tests were added or run. A live deployment and authenticated browser session were not available for end-to-end verification.

## Registration and Contact Us requests (2026-11-25)

- New-user onboarding now asks only for the user's name and optional address. After backend registration succeeds, the session is saved and the app routes directly to the member Home screen; there is no role-choice/admin-vs-member prompt. Admin privileges still come only from the existing Super Admin-approved masjid mapping workflow.
- The phone sign-in screen has a Contact Us action. The form collects name, contact phone, heading/reason, and message, then submits to `POST /v1/support-requests`.
- Contact Us messages are persisted in the new `support_requests` table, limited to three submissions per normalized phone number per 15 minutes, and status-managed (`OPEN`, `IN_PROGRESS`, `RESOLVED`). Super Admin-only list/status endpoints are `GET /v1/support-requests/admin` and `PATCH /v1/support-requests/admin/:id/status`; list pages default to 20.
- The inbox appears as a second segment in the Super Admin Requests screen and as a link from the Super Admin Notices screen. A new message sends FCM to active devices belonging to active Super Admin users; opening the notification takes the Super Admin to Contact Us messages. Push preview includes the heading and sender name; full contact details and message are in the protected inbox.
- Database change is applied to the connected Supabase project (`silah-db`) as migration `support_requests_contact_us_inbox`. The table has RLS enabled, with app access through the Nest backend's database connection. Matching SQL is `backend/prisma/manual-schema-updates/2026-11-25-support-requests.sql`.
- Firebase push delivery still depends on valid Firebase Admin credentials in the deployed backend and active, registered Super Admin FCM devices. The message is saved even if push delivery fails.
- Validation: Prisma client generation and Nest build passed. Targeted Dart analysis reported no compile errors (only info-level lints); direct Dart tooling emitted its existing telemetry permission warning outside the workspace. `git diff --check` passed. No tests were added or run.

## Comprehensive Sandha Architecture & Workflow (User, Admin, Super Admin) (2026-11-25)

This section provides the end-to-end technical reference and operational handoff for the Sandha (monthly contributions/chanda) subsystem across all user roles, Flutter client flows, NestJS backend APIs, and the PostgreSQL/Supabase database.

### 1. Architectural Foundations & Data Model

- **Database Tables & Enums (`schema.prisma`)**:
  - `sandha_plans`: Masjid-scoped subscription plans created by Admin/Finance (`name`, `amount`, `frequency` [`MONTHLY`, `QUARTERLY`, `HALF_YEARLY`, `YEARLY`], `upiId`, `payeeName`, `contactPhone`, `description`, `isActive`, `createdBy`).
  - `sandha_plan_members`: Selective enrollment mapping. Sandha is not automatically charged to all masjid members; individuals (household heads) are explicitly enrolled by phone (`phone`, `name`, `userId` nullable, `autoLinked` boolean, `linkedAt`). When a matching user phone exists or signs up, it auto-links to their User account. Unique constraint: `[planId, phone]`.
  - `sandha_payments`: Immutable/audited payment transactions (`planId`, `planMemberId`, `userId`, `amount`, `method` [`CASH`, `UPI`, `BANK_TRANSFER`, `CHEQUE`, `OTHER`], `status` [`PAID`, `PARTIAL`, `PENDING`, `REJECTED`, `WAIVED`], `receiptNumber`, `proofPath`, `periodStart`, `periodEnd`, `recordedBy`, `verifiedBy`, `verifiedAt`, `notes`, `paidAt`).
- **File Storage**:
  - Private Supabase bucket `silah-private`.
  - Receipt screenshots are stored under structured paths: `sandha-proofs/:masjidId/:userId/:uuid.(jpg|png|webp)`.
  - Never stored in the public `silah-media` bucket. Reads generate short-lived (1-hour) signed URLs via `UploadsService.createSandhaProofSignedUrl()`.
- **Calendar Month Integrity**:
  - All periods require exact calendar month bounds (`YYYY-MM-01` to end-of-month). Enforced server-side via `assertValidPeriod()` and `monthWindow()`.

---

### 2. Member / User Flow (`user`)

- **Screen**: `app/lib/features/sandha/presentation/screens/sandha_screen.dart` (opened from Member Home -> Drawer/Actions).
- **Backend Endpoints Used**:
  - `GET /v1/masjids/:masjidId/sandha/my-status`: Fetches user's plan enrollments and payment history for the active masjid.
  - `POST /v1/uploads/sandha-proof`: Multipart upload of receipt screenshot to private storage. Validates authenticated user, masjid membership, mime type, and 8 MB file limit.
  - `POST /v1/masjids/:masjidId/sandha/payments/proof`: Submits the proof payload (`planMemberId`, `amount`, `periodStart`, `periodEnd`, `proofPath`, optional `receiptNumber`).
- **Client Workflow**:
  1. **Status Resolution**: Computes current month (`YYYY-MM`) status from settled (`PAID`/`PARTIAL`) and pending payments:
     - `PAID`: Full amount settled for the month.
     - `PARTIAL`: Partial amount settled, displays remaining balance.
     - `UNDER REVIEW` / `PENDING_APPROVAL`: Receipt proof uploaded and waiting for masjid admin verification.
     - `UNPAID` / `DUE`: No settlement or pending receipt for the current month.
  2. **In-App UPI Payment**:
     - User taps "Pay via UPI".
     - Generates standard intent URL: `upi://pay?pa={upiId}&pn={payeeName}&am={balance}&cu=INR&tn={Sandha YYYY-MM}`.
     - Launches external UPI app (GPay, PhonePe, Paytm, etc.).
  3. **Payment Receipt Upload**:
     - User selects proof screenshot via image picker.
     - App uploads the image to `POST /v1/uploads/sandha-proof`.
     - App submits `POST /v1/masjids/:masjidId/sandha/payments/proof`, creating a `PENDING` payment record.
  4. **Receipt History & Proof View**:
     - Displays past payment cards with status chips (`Paid`, `Pending Review`, `Rejected`).
     - Tapping a payment with an attached receipt opens full-screen image preview using the secure signed URL.

---

### 3. Masjid Admin / Finance Flow (`admin`)

- **Screens**:
  - Tab 2: `app/lib/features/sandha/presentation/screens/sandha_management_screen.dart` (Top-level Admin bottom navigation item).
  - Tab 5 Settings: `app/lib/features/sandha/presentation/screens/sandha_settings_screen.dart`.
- **Backend Endpoints Used** (Guarded with `JwtAuthGuard`, `MasjidRoleGuard`, `@MasjidRoles(ADMIN, FINANCE)`):
  - `GET /v1/masjids/:masjidId/sandha/plans`: Fetches configured plans.
  - `POST /v1/masjids/:masjidId/sandha/plans`: Creates plan (Name, Amount, Frequency, UPI ID, Payee Name, Contact Phone, Description).
  - `PUT /v1/masjids/:masjidId/sandha/plans/:planId`: Updates plan.
  - `GET /v1/masjids/:masjidId/sandha/members?planId=&month=`: Lists enrolled subscribers with calculated month status (`PAID`, `PARTIAL`, `UNPAID`, `PENDING_APPROVAL`), paid sum, pending sum, balance, and recent payments.
  - `POST /v1/masjids/:masjidId/sandha/plans/:planId/members`: Enrolls subscriber by phone & name with automatic user linking.
  - `DELETE /v1/masjids/:masjidId/sandha/members/:memberId`: Unenrolls subscriber.
  - `POST /v1/masjids/:masjidId/sandha/payments`: Admin records offline or direct payment (`CASH`, `UPI`, `BANK_TRANSFER`, etc.) with receipt number and notes, immediately marked `PAID`.
  - `GET /v1/masjids/:masjidId/sandha/admin/payments?month=YYYY-MM&status=ALL&page=&limit=`: Paginated payment transactions with signed proof URLs and monthly collection summary (`expected`, `collected`, `pendingBalance`, `pendingProofAmount`, `pendingProofCount`).
  - `PUT /v1/masjids/:masjidId/sandha/payments/:paymentId/review`: Approves (`status -> PAID`) or Rejects (`status -> REJECTED`) member-uploaded proof.
- **Admin Workflow**:
  1. **Configure Plan & UPI**: In Settings -> Sandha Settings, admin sets monthly rate, UPI VPA, and recipient display name.
  2. **Selective Enrollment**: In Sandha Tab -> Assigned Members, admin enrolls subscribers either by picking from connected members or entering name and mobile.
  3. **Offline Collection Recording**: Admin records cash or direct transfers in one tap per member.
  4. **Proof Review**: In Sandha Tab -> Payments & Proof Review, admin audits pending receipts with image preview and approves/rejects them.

---

### 4. Super Admin Flow (`superadmin`)

- **Surfaces**:
  - Mobile App Dashboard: `SuperAdminDashboardScreen` (`app/lib/features/admin/presentation/screens/super_admin_dashboard_screen.dart`).
  - Mobile App Masjid Detail: `SuperAdminMasjidDetailsScreen` (`app/lib/features/admin/presentation/screens/super_admin_masjid_details_screen.dart`).
  - Super Admin Web Portal: `web/app.js` (Vercel static web dashboard).
- **Backend Endpoints Used** (Guarded with `SuperAdminGuard`):
  - `GET /v1/dashboard/metrics`: Returns system-wide telemetry:
    - `monthlySandhaExpected`: Aggregate expected revenue across all active plans in all approved masjids (`amount * enrolled_members`).
    - `currentMonthSandhaCollected`: Aggregate sum of `PAID` and `PARTIAL` payments for the current month across all masjids.
    - `totalSandhaCollected`: All-time historical sum of collected Sandha funds.
    - `totalTransactions`: Total payment transactions recorded system-wide.
  - `GET /v1/dashboard/masjids/:masjidId`: Returns individual masjid audit details including that masjid's monthly Sandha due and collected metrics.
- **Super Admin Workflow**:
  - Global overview of financial platform health and active adoption without interfering in local masjid collections.
  - Deep-dive into specific masjids during audit, approval, or support requests.

## Login SIM Phone Number Dropdown (2026-12-13)

- `OtpLoginScreen` (`app/lib/features/auth/presentation/screens/otp_login_screen.dart`) now loads SIM phone numbers on Android via the `silah/device` `MethodChannel` (`getSimPhoneNumbers`) and displays them directly in a `DropdownButtonFormField<String>` on the login page instead of the previous broken `silah/sim` dialog.
- Dropdown items and the selected value render only the formatted phone number (no flag emoji, SIM icon, or SIM/carrier label), plus an `Enter another number` option and automatic text-field fallback when no SIM numbers are detected, permission is denied, or on non-Android platforms.
- `MainActivity.kt` (`app/android/app/src/main/kotlin/com/finytive/silah/MainActivity.kt`) requests `READ_PHONE_STATE` and `READ_PHONE_NUMBERS` (declared in `app/android/app/src/main/AndroidManifest.xml`), reads active subscriptions via `SubscriptionManager` (`getPhoneNumber` on API 33+, `info.number` / `createForSubscriptionId(...).line1Number` fallbacks) and `TelephonyManager.line1Number`, and normalizes/deduplicates numbers before returning `{ permissionGranted, numbers }`.

## Adhan Test Toggle & Announcement Voice Readout (2026-12-13)

- `NotificationService.isTestAlarmMode` (`app/lib/core/services/notification_service.dart`) is set to `false` for normal daily prayer-time Adhan scheduling; switching it to `true` schedules a single 1-minute test alarm via `NotificationService.setPrayerAlarmsEnabled`.
- Announcement notifications (`MASJID_NOTICE` and `BROADCAST`) are sent by `FirebaseService.sendPushNotification` (`backend/src/common/firebase/firebase.service.ts`) as Android data-only (`priority: 'high'`, no top-level `notification` block) with APNs `aps.alert` for iOS.
- On Android, `SilahFirebaseMessagingService.onMessageReceived` speaks both heading and message body sequentially via `TtsManager.speakAnnouncement` (with Tamil `ta-IN` detection per part, `AudioAttributes.USAGE_MEDIA`, and 5s deduplication) across foreground, background, and killed states, while `firebaseMessagingBackgroundHandler` displays the local notification with tap payload and `getNotificationAppLaunchDetails()` handles cold-start navigation.
- On iOS, `AppDelegate.swift` registers `silah/tts` using `AVSpeechSynthesizer` and `NotificationService` triggers `speakAnnouncement` for foreground `MASJID_NOTICE`/`BROADCAST` pushes (iOS background/killed TTS remains restricted by iOS).

## OTP SMS Authentication & Auto-Read (2026-12-17)

- `POST /v1/auth/otp/send` (`AuthController` -> `AuthService` -> `OtpService` + `SmsService` in `backend/src/modules/auth/sms/sms.service.ts`) generates a cryptographically random 6-digit OTP, persists it in `otp_verifications` with 5-minute expiry (`expiresAt = now + 5m`), invalidates prior unused OTPs for that phone, and dispatches SMS via `POST https://sms.nettyfish.com/api/v2/SendSMS`.
- Nettyfish SMS payload uses `SenderId`, `ValidityPeriod` (`5m` by default), `MobileNumbers` (10-digit mobile number without `91`/`+`), `ApiKey`, `ClientId`, and `Message` matching the DLT template: `Dear User. Use {#var#} as your Silah login code. This OTP is valid for 5 minutes. Never share it with anyone, even if they claim to be from Silah.By FINYTIVE`.
- Configure `NETTYFISH_API_URL`, `NETTYFISH_SENDER_ID`, `NETTYFISH_API_KEY`, `NETTYFISH_CLIENT_ID`, and `NETTYFISH_VALIDITY_PERIOD` in `backend/.env` / deployment secrets. Never commit credentials. In non-production when credentials are empty, external dispatch is skipped with a warning and `debugOtp` is returned for local testing; in production missing credentials throw `503`.
- `OtpService.verifyOtp` enforces 5-minute expiry and up to 5 invalid attempts on the latest unused OTP record (`OTP is invalid` on mismatch). `AuthService.verifyOtp` matches normalized/10-digit/raw phone formats, auto-links Sandha records, and returns JWT tokens and user/role state.
- Flutter `OtpLoginScreen` starts `SmsOtpService` (`app/lib/core/services/sms_otp_service.dart`), calls `ApiService.instance.sendOtp(phone)`, and navigates to `OtpVerificationScreen` (`app/lib/features/auth/presentation/screens/otp_verification_screen.dart`).
- `OtpVerificationScreen` displays a live 5-minute countdown timer (`MM:SS`) and 30-second resend cooldown, receives incoming SMS OTPs on Android via the `silah/sms` `MethodChannel` (`MainActivity.kt` `BroadcastReceiver` with `RECEIVE_SMS` permission), auto-fills the 6-digit input, and auto-validates via `POST /v1/auth/otp/verify` before routing to `SuperAdminDashboardScreen`, `AdminDashboardScreen`, `OnboardingScreen` (new/un-onboarded users), or `HomeScreen`.

- Android Qibla compass readings now stream from `EventChannel('silah/compass_events')` in `MainActivity.kt` (`NativeCompassStreamHandler`) instead of `flutter_compass_v2` on Android, eliminating `D/FlutterCompass: Compass sensor is unreliable, device calibration is needed.` logcat spam while keeping `FlutterCompass` for iOS.

- Android `MASJID_NOTICE` and `BROADCAST` data-only FCM pushes now also post their high-priority status-bar notification directly in `SilahFirebaseMessagingService.kt` (channel `silah_announcements`, `ic_stat_silah`, tap `PendingIntent` routed via `MainActivity` -> `silah/device`) so status-bar delivery does not depend on waking a Dart background isolate; `NotificationService` skips duplicate Android display for those types and masks notification IDs to 32-bit signed integers. `NotificationService` also stores `silah_cached_fcm_project_id` and refreshes the cached FCM token if the Firebase project changes (`fireinthehole-7e1c8`).
- OTP verification in Flutter is currently bypassed via `OtpLoginScreen.requireOtpVerification = false` (`app/lib/features/auth/presentation/screens/otp_login_screen.dart`), restoring `checkUser` -> `loginDirect` / `OnboardingScreen` for now; set `requireOtpVerification = true` to re-enable the Nettyfish SMS OTP flow.

## Family Head, Family Members & Sandha Payment Restriction (2026-12-19)

- Added `FamilyRelationship` enum (`SPOUSE`, `SON`, `DAUGHTER`, `FATHER`, `MOTHER`, `BROTHER`, `SISTER`, `GRANDFATHER`, `GRANDMOTHER`, `OTHER`) and `FamilyMember` model (`family_members` table) in `backend/prisma/schema.prisma`, plus repeatable SQL in `backend/prisma/manual-schema-updates/2026-12-19-family-members.sql` (with RLS enabled). Run the SQL against your database before deploying/testing against live DB.
- Added authenticated endpoints in `UsersController` / `UsersService`:
  - `GET /v1/users/family` returns `{ role: 'HEAD' | 'MEMBER', canPaySandha, familyHead, members }`.
  - `POST /v1/users/family` adds a family member (`name`, `relationship`, optional `phone`) and auto-links `memberUserId` if an account already exists with that phone. Rejects linked family members adding members, self-phone links, duplicate phones, and linking an existing head of another household.
  - `DELETE /v1/users/family/:memberId` removes a member (Family Head only).
- `AuthService.autoLinkSandhaRecords` now also auto-links matching `family_members.member_user_id` rows when a user registers or signs in via `loginDirect` / `verifyOtp`.
- `SandhaService.submitPaymentProof` enforces family-head-only payment via `assertCanPaySandhaAsFamilyHead(userId)`, throwing `403 Forbidden` if a linked family member attempts to submit a Sandha payment proof.
- Flutter adds `FamilyMembersScreen` (`app/lib/features/family/presentation/screens/family_members_screen.dart`), linked from **My Profile** and the Drawer in `HomeScreen`. `SandhaScreen` loads `GET /v1/users/family`, displays the Family Head/Member banner, and hides/blocks **Pay with UPI** and **Upload receipt** for linked family members.

## Android Force Update (2026-12-23)

- Implemented using **Google Play In-App Updates** (`IMMEDIATE` mode) with no backend or database changes required.
- Added `com.google.android.play:app-update-ktx:2.1.0` in `app/android/app/build.gradle.kts`.
- `MainActivity.kt` integrates `AppUpdateManager` on `MethodChannel('silah/in_app_update')` (`checkForImmediateUpdate`), starts Google Play's full-screen immediate update flow when `UPDATE_AVAILABLE` or `DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS` and `AppUpdateType.IMMEDIATE` is allowed, and resumes in-progress updates automatically in `onResume()`.
- Flutter `AppUpdateService` (`app/lib/core/services/app_update_service.dart`) wraps the channel call and is invoked from `_InAppNotificationBridge` in `app/lib/app.dart` on app startup and whenever the app resumes from background. Fails silently on non-Android platforms, debug/sideloaded builds, or when Play Services is unavailable.

## Flutter UPI Payment Plugin for Sandha Collection (2026-12-24)

- Implemented a zero-dependency in-repo native UPI payment plugin on `MethodChannel('silah/upi')` instead of abandoned third-party pub.dev UPI packages (AGP 8 / Kotlin 2 / JVM 17 / Android 14+ compatible).
- **Android native**: `app/android/app/src/main/kotlin/com/finytive/silah/UpiPaymentHandler.kt` wired into `MainActivity.kt` (`configureFlutterEngine`, `onActivityResult`, `onDestroy`).
  - `getInstalledUpiApps`: queries `ACTION_VIEW` for `upi://pay` and returns deduplicated, sorted apps with PNG icon bytes.
  - `startUpiTransaction`: launches the selected UPI app with `upi://pay` parameters (`pa`, `pn`, `am`, `cu`, `tn`, `tr`), parses the returned `response` extra case-insensitively (`status`, `txnId`, `txnRef`, `approvalRefNo`, `responseCode`), and normalizes status to `SUCCESS`, `PENDING`, `FAILURE`, or `CANCELLED`.
- **Platform manifests**:
  - `app/android/app/src/main/AndroidManifest.xml`: added common UPI app `<package>` entries under `<queries>` alongside the existing `upi` intent query for Android 11–15 package visibility.
  - `app/ios/Runner/Info.plist`: added `LSApplicationQueriesSchemes` (`upi`, `tez`, `phonepe`, `paytmmp`, `bhim`, `credpay`, `ppe`, `paytm`) for the iOS `url_launcher` fallback.
- **Flutter service & UI**:
  - `app/lib/core/services/upi_payment_service.dart`: typed `UpiAppInfo`, `UpiPaymentRequest`, `UpiPaymentResult`, transaction reference generator (`SLH<timestamp><rand>`), Android `MethodChannel` calls, and iOS `url_launcher` fallback (`UpiPaymentStatus.launched`).
  - `app/lib/features/sandha/presentation/screens/sandha_screen.dart`: **Pay with UPI** now queries installed UPI apps on Android, shows a Material 3 bottom sheet picker with real app icons, launches the chosen app, and automatically submits `SUCCESS`/`PENDING` transactions to the backend for admin verification. Receipt screenshot upload remains available as a fallback.
- **Backend persistence**:
  - Added `SubmitUpiPaymentDto` in `backend/src/modules/sandha/dto/sandha.dto.ts` and `POST /v1/masjids/:masjidId/sandha/payments/upi` in `SandhaController`/`SandhaService`.
  - Enforces family-head-only payment (`assertCanPaySandhaAsFamilyHead`), duplicate-pending checks, and remaining-balance validation. Stores `method: 'UPI'`, `status: PENDING`, `receiptNumber` (`txnId` / `approvalRefNo` / `txnRef`), and structured metadata in `notes` for admin review in the existing Payments & Proof Review tab. No Prisma schema migration was required.
- **Validation**: `npm --prefix backend run build` passed. `git diff --check` passed.

## Announcement Bulk Actions & Reshare (2026-12-24)

- **OTP build flag**: `OtpLoginScreen.requireOtpVerification` in `app/lib/features/auth/presentation/screens/otp_login_screen.dart` now uses `const bool.fromEnvironment('REQUIRE_OTP_VERIFICATION', defaultValue: kReleaseMode)` so debug/profile builds default to `false` and Play Store release builds automatically default to `true`.
- **Mark all read & Clear all (all roles)**:
  - Backend: `PUT /v1/announcements/read-all` (`markAllRead`) and `DELETE /v1/announcements/clear-all?status=ALL|READ|UNREAD` (`hideAllForUser`) in `BroadcastAnnouncementsController` / `AnnouncementsService` update `AnnouncementUserState` per user in a transaction (`updateMany` + `createMany` with `skipDuplicates: true`). Placed above parameterized `:id/*` routes.
  - Flutter: `AnnouncementsScreen` (`app/lib/features/announcements/presentation/screens/announcements_screen.dart`) adds a **Mark all as read** action button (on Unread tab) plus an overflow menu with **Mark all as read** and **Clear all notices** (with confirmation dialogs), calling `ApiService.markAllAnnouncementsRead()` and `ApiService.clearAllAnnouncements(status: 'ALL')`.
- **Reshare notification (Masjid Admin & Super Admin)**:
  - Backend: `POST /v1/masjids/:masjidId/announcements/:id/reshare` (`MasjidRoles(ADMIN, ANNOUNCEMENT)`) and `POST /v1/announcements/broadcasts/:id/reshare` (`Roles('SUPER_ADMIN')`) update `publishedAt` to `now()`, reset `AnnouncementUserState` (`readAt: null, hiddenAt: null`) so recipients see the notice as Unread again, and re-dispatch FCM pushes via shared `sendMasjidNoticePush` / `sendBroadcastPush` helpers. Returns `{ recipientCount, successCount }`.
  - Flutter: Added **Reshare** icon buttons and confirmation dialogs in `admin_dashboard_screen.dart` (Masjid Admin notices) and `super_admin_dashboard_screen.dart` (Super Admin broadcasts with audience selector: All Users / Masjid Admins / Musallis), calling `ApiService.reshareAnnouncement` / `ApiService.reshareBroadcastAnnouncement`.

## Profile Edit, Masjid Association Consent & Transfer Family Head (2026-12-24)

- **Profile Edit (Name & Photo)**:
  - Backend: Added `POST /v1/uploads/avatar` in `UploadsController` (authenticated, JPG/PNG/WEBP, max 5 MB, stores in `avatars` folder). Reuses existing `PUT /v1/users/profile` (`UpdateProfileDto`).
  - Flutter: Added `ApiService.uploadAvatar(filePath)` and `ApiService.updateProfile({name, avatarUrl})` (updates and persists `currentUser` in secure storage). Updated `_buildProfileTab()` in `home_screen.dart` with real `avatarUrl` display and an **Edit Profile** dialog (gallery picker + name field).
- **Masjid Association Consent (Sandha gating)**:
  - Schema/SQL: Added `isAssociated` (`Boolean @default(false)`) and `associationConsentAt` (`DateTime?`) to `Membership` in `backend/prisma/schema.prisma` and repeatable SQL `backend/prisma/manual-schema-updates/2026-12-24-membership-association-consent.sql`.
  - Backend: Added `POST /v1/masjids/:id/association-consent` (`AssociationConsentDto { consented: boolean }`). `getMyMasjids` and `getMembers` now return `isAssociated` / `associationConsentAt`. `SandhaService.submitPaymentProof` and `submitUpiPayment` enforce `assertMasjidAssociationConsent`.
  - Flutter: Added consent checkbox cards in `SandhaScreen` and `FamilyMembersScreen`, gating Sandha payment actions until the member confirms association. Masjid Admin Members tab displays `Associated` / `Pending consent` badges.
- **Transfer Family Head**:
  - Backend: Added `POST /v1/users/family/transfer-head` (`TransferFamilyHeadDto { memberId, previousHeadRelationship? }`) in `UsersController` / `UsersService`. Requires target member to have a linked Silah account (auto-links by phone if possible), re-parents all other members under the new head, removes the promoted member's subordinate row, and inserts the previous head as a member under the new head inside a Prisma transaction.
  - Flutter: Added `ApiService.transferFamilyHead` and a **Make Family Head** button + confirmation dialog (with relationship picker for the previous head) on each member card in `FamilyMembersScreen`.
