# Changelog

All notable changes to the ClassGrid Android app are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [1.3.2] - 2026-12-24
### Added
- **24-hour calendar week view** — week view now spans `00:00–24:00` inside a scrollable grid with a sticky day/all-day header, quiet-hours shading (`00:00–07:00` and `22:00–24:00`), a solid `07:00` divider, and earlier/later jump pills when events are scrolled out of view

### Changed
- **Open on current time** — calendar week view now opens focused on the current time and preserves your scroll position when switching weeks

### Fixed
- **Late `at` events** — point-in-time events after 9 PM are no longer clamped to `21:00`

## [1.3.1] - 2026-12-21
### Added
- **Editable lecture timing & venue** — edit lecture sessions (day, time, venue override) on any course in Plan, including Slot X and lecture-only courses, with a **Reset** option for official timings
- **Separate attendance requirements** — set different required attendance percentages for lectures, tutorials, and labs per course
- **Course search filters** — filter courses by **slot** and **credits** in addition to department
- **Non-graded CGPA options** — added `S` and `NGU` grade selections excluded from SGPA/CGPA calculations

### Fixed
- **Notification permission loop** — Android notification and exact-alarm permissions are now requested once on first launch (or when enabling post-class attendance prompts) instead of every app open

## [1.3.0] - 2026-11-04
### Added
- **Account deletion** — new Account screen (drawer → Account) deletes your plan, calendar events, attendance, reminders and push tokens. Shared content you posted stays for other students without your name on it
- **Privacy policy** — in-app link plus a public page

### Changed
- **Student and roster search now requires IITD login** — student records are no longer visible to anonymous visitors

## [1.2.7] - 2026-07-27
### Added
- **Cancel class** — on Calendar, mark a planned class as cancelled (shared for everyone); cancelled sessions show in red with “(cancelled)” and who marked them; any signed-in student can **Undo cancel**

## [1.2.6] - 2026-07-26
### Added
- **Auto refresh course catalog** — the app now automatically refreshes the course catalog to keep class data up to date

## [1.2.5] - 2026-07-26

### Fixed
- **Plan / Calendar venues** — lecture halls now refresh from the live catalog when allotment data updates (no longer need to remove and re-add a course)
- **Venue sync accuracy** — tutorial slots like `HUL231(T4)` are no longer treated as lecture halls; Textile (`TX`) and Workshop (`WS`) rooms are recognized in the allotment chart

## [1.2.4] - 2026-07-22

### Added
- **Plan day sheet** — tap a weekday column (or class block) to list that day’s classes with times and venues

### Fixed
- **Calendar day sheet venues** — class rows now include lecture hall (was missing because the sheet skipped catalog hall enrichment)

## [1.2.3] - 2026-07-21

### Fixed
- **Plan sync (Android → server)** — adding/editing courses on the app now saves to `PUT /api/me/plan` again (a leftover “skip next save” flag was swallowing the first edit after login, so changes stayed local-only and never appeared on web)

## [1.2.2] - 2026-07-18

### Added
- **Lecture halls on Plan and Calendar** grids (web and app) — LEC/TUT/LAB labels; multi-hall short form `LH 318+…` (full list on hover / title)
- **2601 room allotment** synced into the catalog (venues + campus rooms list)

### Changed
- **Calendar day sheet (app)** shows venue on each class row; tap anywhere on a day column (header, empty slots, or class blocks) to open the day sheet

### Fixed
- Stale plans without halls pick up venues from the live catalog on Plan and Calendar
- Flutter catalog cache no longer sticks on a hall-less snapshot after venue sync (ETag bump + refetch when cache has no halls)
- Calendar week hour rail / day sheet layout on narrow screens (app)

## [1.2.1] - 2026-07-16
### Added
- **Markdown Rendering in Changelogs** - added markdown rendering for changelogs.
- **Current-time line** on Calendar week view (today’s column only, with a soft glow); web and app

### Changed
- **Professor / student detail** course lists use a two-column card grid with an editorial masthead (web)
- **Admin Client** column shows Web / App; clients send `X-ClassGrid-Client` on API requests so new audit and feedback rows record the channel
- **Calendar day view** opens as an anchored popover under the day (web); quieter header (“Quiet day”) and text-link add actions; app day sheet matches the same content pattern

## [1.2.0] - 2026-06-26

### Added
- **FCM broadcast notifications (Android)** — added remote notification support.

### Changed
- **Empty halls** uses the same building tabs as Rooms (**LHC** default, Blocks **I**–**VI**); LHC free/marked rooms are grouped by floor
- **Release signing** — production APKs use a fixed release keystore (fixes sideload “package conflicts” when updating; uninstall once if upgrading from older debug-signed builds)

## [1.1.9] - 2026-06-19

### Added
- **Campus room fallback** on Rooms (web and app): when the active catalog has no venue data yet, browse room names from the last room allotment chart with **Schedule pending** labels until catalog venues are imported
- **Previous offerings** on the current-semester course page — opens full semester history (Courses tab and web offering view)
- Student explorer under **Tools → Students**: search by name or kerberos, enrollments across semesters, hostel when known

### Changed
- **Rooms browse** uses building tabs below search (**LHC** default, Blocks **I**–**VI**) instead of a per-prefix dropdown; LHC rooms are grouped by floor (first digit after `LH`, e.g. `LH 121` → Floor 1)
- Course catalog opens the **current-semester offering** (schedule, roster, policy); use **Previous offerings** for archived terms
- Student kerberos matching includes both `aa1234567` and `abc123456` formats in explorer and rosters

## [1.1.8] - 2026-06-18

### Fixed
- Check for updates on the About screen (works from pushed routes)

## [1.1.7] - 2026-06-18

### Added
- In-app changelog, optional update prompts, and What's New after updating
- Check for updates and release history in About

## [1.1.6] - 2026-06-18

### Added
- Optional update prompts when a newer APK is available
- Release history and manual update check in About
- What's New sheet after updating to a new build

### Changed
- Force-update gate now uses a separate minimum version threshold
