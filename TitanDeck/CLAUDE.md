# TitanDeck - notes for Claude

A native SwiftUI iPad app (iPadOS 26+, landscape only, bundle id
`uk.co.elexproductions.titandeck`) for running an Avolites Titan lighting PC
from a film/TV set. A physical Elgato Stream Deck on the iPad's USB-C hub fires
Titan playbacks over the Titan WebAPI. From M5, a full-screen FreeRDP remote
desktop of the Titan PC fills the screen.

Landscape is enforced three ways (`App/DeviceSetup.swift`): the Info.plist
iPad list, the app delegate's mask, and (0.39) `DeviceSetup.holdLandscape`,
called whenever the root view turns taller than wide or the device turns.
iPadOS 26 can rotate a landscape-only app to portrait with the rotation lock
off, so it requests landscape again (the way the iPad is held). Don't use
`prefersInterfaceOrientationLocked`: it would also stop the 180 degree flip.

The person you're working with is a lighting tech, not a full-time developer
(basic-to-mid HTML/CSS/JS/PHP, new to Swift). Explain Swift and Xcode concepts
briefly when they come up, and keep it conversational.

## grandMA consoles (0.48)

- **One contract, two consoles.** `MA/ConsoleModel.swift` has what a console says (`ConsoleEvent`) and what it can be
  asked (`ConsoleRequest`); `MA3Link` and `MA2Link` each speak their console's language. `ConsoleStore` sits on top and
  is all the views know. It never touches Titan, Deck or Remote.
- **grandMA3 needs nothing installed.** `Resources/MA3/boot.lua` goes over the console's own OSC input in pieces
  (`/cmd` with `Lua "..."`; needs Enable Input and a line with Receive = Yes and Receive Command = Yes), opens a UDP port on the console
  (8800 to 8807), and everything after goes over that. `core.lua` follows over that port, with a fingerprint
  of itself in it (`MA3Wire.stamped`), so a console running an older one gets the new one.
- **Rules for the console code** (it runs in a `Timer`, on the thread that draws the console's screens): never wait,
  never loop unbounded, guard every read, `CmdIndirect` for anything that could open a question on screen. boot.lua may
  not contain a double quote, a dollar sign or `]==]`.
- **Hard keys are Quickeys.** The console code keeps one Quickey ("TitanDeck key", note TitanDeck, first free from
  9001), sets its Code and presses it. A Quickey pressed directly is always one whole tap. The MA key has to
  stay down, so it's a second Quickey (code MA1) on an executor of a page of its own (both the first free from 9001),
  held by pressing that executor. A Shift sent with `Keyboard()` worked on
  one onPC run and not another (perhaps only with keyboard shortcuts on), so it isn't used.
- **Found on the real onPC 2.5.1.1** (Windows): it runs Lua 5.5 (CI has 5.4: a loop variable can't be assigned to). A
  plain `socket.udp()` opens an IPv6 port there and never hears the app, so boot.lua uses `udp4()`. An OSC command of
  2000 bytes runs, one of 4000 silently doesn't. The mock has the first two quirks; keep adding them as they're found.
- **Show Reader** (`MA/Starter/ShowReader.swift`, `Resources/MA3/reader.lua`): lists what's in the show open on the
  console, to look through and share. reader.lua only reads: no `Cmd`, no `Set`, nothing selected or stored, and
  `reader-test.lua` fails if it does. It runs as a long job (`D.start`), keeps its answer as JSON text in `D.shown`,
  and the app fetches that in 4400-byte pieces with `MA3Link.runData` (bytes, since a piece can end mid-letter).
  `ConsoleShow` reads the answer loosely: `D.json` writes an empty table as `[]`, whatever it was meant to be.
  Each reading has an id (`D.shownFor`): state, pieces and the ending Lua do nothing for another reading's, so two
  devices never mix, and `ShowReader.read` always ends its own on the console (Stop, closing the screen, giving up).
  It never sends the link's global `stop`, which would stop a Starter build. The state look stamps `D.shownAt`; a
  reader nobody has looked at for 8 seconds (the iPad asleep or off the network) ends itself and keeps nothing. A
  start refused with "Show Reader is still running." is asked again a few times, and the screen makes a new read
  wait for the stopped one to have ended. The reader puts back the job that was
  there (`D.job`), so a build's log survives a read. Text is cut on a whole letter and written as JSON a table at a
  time between pauses. `Used` on a universe, type or mode is a count of fixtures, not channels. Only the selected
  data pool is read, and the screen says so. Lua sent in parts is kept per device (`ops.put`/`ops.run` in core.lua;
  boot.lua's shared lot is only used until core is up), and `runData` sends one upload at a time.
- **Showfile Starter** (`MA/Starter/`, `Resources/MA3/starter.lua`): the app plans the rig (`RigPlan`), writes a recipe
  into starter-live.lua (over the link) or starter-plugin.lua (USB stick), and the console builds it as a long job
  (`D.start`, in a Timer of its own: a command after a pause in a coroutine we made
  ourselves crashes onPC, and the mock refuses one), which carries on if the iPad sleeps and tidies up when asked to stop. It saves under a new name before
  adding anything and only uses free pool numbers. `starter-test.lua` tests it on the mock.
  **Bands** (`RigBand`, `ShowRecipe.bands`) are runs of universes that reach the lights the same way. The TV & Film
  default is three: 1-6 wired on the console's DMX sockets and sACN, 7-10 wired on sACN, 11-17 wireless on sACN.
  A band's universes are all sent to the console, lights on them or not, and a row that fills a universe carries
  on inside its band and never leaves it. A recipe with no fixtures but universes to set up is a real build
  (`RigPlan.isOnlyUniverses`): the console then only does DMX output. A universe has a network output
  (`RigUniverse.network`) and can also be on a console DMX socket (`onSocket`); the saved `Output.port` case is
  from before and reads as "socket only", so keep it. Sockets live under
  `Root().DeviceConfigurations.OutputStations` (`XLRA`..`XLRH` on the station the network calls Local). A real
  socket always carries some universe, so the Starter only takes one whose universe has no lights on it and isn't
  wanted, and says which universes got none. Masters go on the executor page for the main groups only: All, each
  kind of light, Wired and Wireless (`build.masters`), carrying on to a second page past executor 215. A group
  only masters once it has a `Mode`: a new group has None, and putting it on an executor gives it the show's
  preference (Positive on onPC 2.5.1.1, highest wins), so the Starter sets Scaling itself and falls back to
  Negative. A master's level moves a frame after the command, so read it back in a later call, not the same one.
  Bands are changed through `ShowRecipe.setBands`, which sets up universes that changed band and otherwise only
  changes what changed about the band.
  **Titan sheet** (`TitanSheet`, `TitanPatchCheck`, `StarterTitanPage`): the same recipe and plan as steps to build
  by hand on Avolites Titan, and a check of Titan's patch against the plan through the Host's read-only
  `GET /api/v1/patch`. Nothing is sent to Titan, ever: no show file, no macro, no WebAPI or desk-link call. AppState
  hands the patch reader down as a closure (`App/StarterTitanPatch.swift`, `App/TitanPatchFromHost.swift`), so the
  Starter never sees a Host type. Every sentence about Titan on the sheet is from Avolites' Titan 19 manual: check a
  new one against the manual before adding it, and say on the sheet what the manual doesn't say. The hardware
  picker's raw values are saved (`starter.titanHardware`): never rename them.
  Types come from the console's libraries (Astera, ARRI and Robe only from the grandMA2 one, where a fixture's modes can
  be spread over files like `titan tube`, `titan tube ` and `titan tube 5`), so it tries each until one has the mode.
- **A press can open a question** (Store onto something: Overwrite, Merge?), and `Cmd` doesn't return until it's
  answered. So keys and taps take turns in a timer of their own (`presser`), never in the tick: the link stays up, new
  keys are refused, releases go through `CmdIndirect`, and the status part's `ask`
  and `answers` show the question and its buttons in the app (MA's web remote doesn't), which `answer` presses. A box to type into
  (a name, an encoder's calculator) is no question: keys go to it, Esc closes it.
- **Presses never arrive late.** `ConsolePress`: anything that has waited over a second is dropped and said so, except
  letting go. A device that goes quiet for 12 s has its held executors and MA key let go by the console.
- **grandMA2** (`MA/MA2/`, never tried on a console): its web remote's websocket (`ws://host/?ma=1`), with telnet 30000
  as the fallback (commands and keys only). Setup on the console: Remotes = Login Enabled, a user other than
  Administrator, three remotes at most. It doesn't say which page it's on (page 0 = the console's page), shares no pool
  contents (tiles are numbers) and only the previous, current and next cue. Anything held is let go of before a page
  change made from the app; one changed on the console itself could still leave a Flash on.
- Tests: `Tools/ma3-test/run.lua` (`lua5.4 run.lua` in that folder; also a CI job) runs the console code against
  `mock.lua`. The mock proves logic, not the console.
- MA's software, libraries, images and show files never go in this repo (it's public).

## Companion Shows and GDTF (0.56)

- **One list of shows.** `Companion/Shows/` and the Showfile Starter both use `ShowRecipeStore.shared`, `ShowRecipe` and
  `RigPlan`. Never make a second store on the same file (each would save over the other), nor a second way to address lights.
  The Shows pages for fixtures and universes are the Starter's own views.
- `ShowFile` is the `.slapp.json`: version 2 is a `ShowRecipe` and the added fixtures it uses; version 1 is the old web
  app's, turned into rows that keep their addresses. Numbers from a file go through `ShowRecipe.inRange()`.
- `PatchList` (lines, CSV) and `CheatSheet` (what's on the PDF) are pure; `CheatSheetPDF` only draws.
- **GDTF** (`Companion/GDTF/`): `ZipArchive` reads the zip, `GDTFFile` the description. Pixels are written once and referred
  to (`GeometryReference` with its `Break`s), so the geometry tree is walked to find where each channel lands; the old app
  didn't, and got pixel lights' footprints wrong. Separate breaks are counted as one block, and a note says so. A Beam's
  PowerConsumption is the light source only and 1000 W by default, so it's never used as the light's power.
- Added lights live in `OwnFixtures` (own-fixtures.json); `CompanionLibrary.shared` is them and the bundled ones, so read it
  afresh rather than keeping a copy. `Fixture.origin` is nil for bundled ones.
- Left out on purpose: the old app's MA3 address macro (the Starter patches the console itself) and plot tagging (not asked for yet).

## Rule 1: never change project settings in Xcode's UI

`TitanDeck.xcodeproj` is **generated** from `project.yml` by XcodeGen and is not
in git. Anything changed in Xcode's target settings, Signing & Capabilities,
Info tab, build settings or package list is **wiped** the next time the project
is regenerated, and CI regenerates it on every build.

- Bundle id, version, deployment target, Info.plist keys, entitlements, Swift
  packages, build settings, signing team: edit `project.yml`.
- `Resources/Info.plist` and `Resources/TitanDeck.entitlements` are generated
  too (and gitignored). Change them through `project.yml`.
- New Swift files: just create them under `Sources/` (or `Tests/`). XcodeGen
  picks up everything in those folders, so they don't need adding to the project.
- After changing `project.yml` or adding/removing files, the project must be
  regenerated: `xcodegen generate` in this folder. If you can't run shell
  commands, ask the user to run it in Terminal, then reopen the project.

## Layout

```
TitanDeck/
├── project.yml   XcodeGen spec - the real project settings
├── Sources/
│   ├── App/        TitanDeckApp, AppState (the only place the layers meet), RootView,
│   │               TitanIntents (App Intents: Fire Playback, Run Macro)
│   ├── Deck/       DeckSessionController (Stream Deck Kit), DeckRenderer, KeyDefinition,
│   │               DeckProfile (+ default 15-key portrait profile), DeckProfile+Editing (page/key
│   │               edits, keeps page links valid), ActionDraft (form model), ProfileStore (JSON)
│   ├── Titan/      TitanAction, TitanEndpoints (URL builders), TitanClient (actor)
│   ├── Remote/     RDPSession (Swift side), RDPView (canvas + touch mapping + hardware keyboard), RemoteView,
│   │               RDPSettings, RDPGeometry, RDPKeyboard (HID usage -> set-1 scan code, 0x100 = extended;
│   │               RDPTyping: on-screen keyboard text -> keys or Unicode, `titan_rdp_unicode`),
│   │               CertificateTrustStore (trust on first use)
│   │   └── Bridge/ titan_rdp.c/.h - the only code that touches FreeRDP's C API
│   ├── Companion/  The lighting companion, rebuilt natively (M12+):
│   │   ├── Model/  Fixture (matches the old app's JSON), FixtureLibrary, CompanionUnits,
│   │   │           GelSearch (+ ColourDistance), FXLibrary (FX index, pure)
│   │   ├── Calc/   Photometry, Dimming, Stops, PowerBudget, Cable, Flicker, Exposure, LetterIndex,
│   │   │           ColourMaths, Sun - pure maths ported from lighting-companion/src/services/calc
│   │   ├── GDTF/   ZipArchive, GDTFFile (a .gdtf to a Fixture, pure), import and edit views
│   │   ├── Shows/  ShowFile, PatchList, CheatSheet (pure), CheatSheetPDF, ShowsView, CheatSheetView
│   │   └── Views/  CompanionView (split view), fixture library/detail/compare, one view per tool
│   ├── MA/         grandMA consoles (0.48): ConsoleModel + ConsoleKey (the contract), Console/ (store, tab, layouts),
│   │               MA3/ (link to our code on the console), MA2/ (web remote link), Starter/ (Showfile Starter)
│   ├── UniFi/      Wi-Fi tab (M17): UniFiModels (API shapes, channels, ChannelAdvisor - pure),
│   │               UniFiConnection (login, cookies/CSRF, certificate trust on first use),
│   │               UniFiStore, UniFiView, UniFiSetupView
│   ├── FileDrop/   Send to PC (M16): FileDropStore (queue, Host or bookmarked folder),
│   │               FileDropCopier (chunked copy, pure), FileDropView, FileDropSetupView
│   ├── Host/       TitanDeck Host on the PC (M18): HostAPI (models + URLs, pure - mirrors
│   │               TitanDeckHost/src/Core/Api/Messages.cs), HostClient, HostDiscovery
│   │               (Bonjour), HostStore (pairing, health, From PC), pairing + status views
│   ├── Settings/   SettingsView, DeckEditorView (M4), KeyInspectorView (M4)
│   └── Support/    Logger (Log.titan / Log.deck), HexColor
├── FreeRDP/        build.sh (FreeRDP + OpenSSL -> FreeRDPKit.xcframework), fetch.sh, versions.env
├── Vendor/         downloaded FreeRDPKit (gitignored) - never edit or commit
├── Watch/          watchOS app (GoView, WatchModel). Shares Titan/ + WatchCommand with the phone app
├── Tests/          XCTest unit tests (endpoints, profiles, editing, store, client)
├── Resources/Companion/ fixtures.json (251 fixtures; DMX modes from the makers' charts, merged by
│                   Tools/merge_fixture_modes.py), gels.json (LEE/Rosco/GAM,
│                   built by Tools/import_gels.py), flicker.json (researched refresh rates by fixture id)
├── Tools/          export_companion_data.ts - regenerates Resources/Companion;
│                   merge_fixture_modes.py - checks researched DMX modes (footprints add up,
│                   no clashing slots) and folds them in. Modes carry the maker's number and
│                   brief ("Mode 89 · D CCT GM CRO RGB"); big pixel modes list cell 1 with
│                   repeatCells / cellSize / cellStart;
│                   tag_pixel_cells.py - stamps each pixel-mode channel with its cell (and
│                   cellGroup on multi-set fixtures). Run it after merge_fixture_modes.py.
│                   pixel-layouts.json (by fixture id) holds each pixel fixture's face and
│                   how cells group its pixels, from the manuals; PixelMapView draws it
└── docs/           TESTFLIGHT_SETUP.md, TEST_PLAN.md
```

The Deck, Titan and Remote layers never reference each other. `AppState` wires
them together (e.g. `deck.onAction` -> `titan.perform`). Keep it that way.

## Milestones

| | Milestone | State |
| --- | --- | --- |
| M1 | PC prep: RDP Wrapper, WebAPI enabled, static IP | On the Titan PC, not code |
| M2 | Project skeleton, Stream Deck Kit, deck draws keys | Done |
| M3 | Titan client, keys fire playbacks, latency log | Done |
| M4 | Profile editor UI: pages, labels, colours, action inspector (`Settings/DeckEditorView.swift`, `Settings/KeyInspectorView.swift`) | Built - needs testing on the iPad |
| M5 | FreeRDP remote view in `Remote/`, touch-to-mouse mapping | Built - needs testing against the Titan PC |
| M6 | RDP reconnect with backoff + dimmed last frame, always-visible connection pill (Titan heartbeat, RDP, network interface), Local Network permission check | Built - needs testing on set. Earlier: idle timer, background warning (removed in 0.39.2, the user asked; the connection log still notes it), three-finger settings gesture, Keychain password |
| M7 | 8-hour show-day soak test + in-app connection log (Settings -> Soak test log: totals, events, CSV export) | Log built - the soak test itself is on set |
| M8 | Light keys for live playbacks (polls /titan/handles/Playbacks every 1 s), profile export/import via Files / iCloud Drive | Built - check on the real Titan that handles report user numbers |
| M9 | iPhone + iPhone Duo: on-screen deck drawn from the same profiles (Stream Deck Kit is iPad-only), adaptive layouts, App Intents (Shortcuts, Siri, Action button, Control Center) | Built - needs testing on an iPhone. iPhone Duo simulator needs Xcode 27.1 |
| M10 | Apple Watch: cue list (0.46.1: the deck's GO keys, then Titan's named playbacks; tap = go, swipe = release) and a numbered GO button (tap, 0.43.1), via the iPhone app | Built - the user has it on a Watch |
| M11 | Default deck: 15-key Stream Deck in portrait - Avolites keypad (digits, Exit, Enter, Clear, @), Intensity +/-1/5/10%, Playbacks; Menu key (hold 1 s since 0.17) opens a menu of layouts; Titan command line shown on the Deck tab | Built - test on Titan |
| M12 | Companion tab, core: fixture library (search, filters, specs, DMX chart, compare), beam/photometry, stops, power + cable, colour + gels (RGB/HSI converter, green/magenta), flicker (per fixture, with fixes), sun on a map with a time slider, units & mains | Built |
| M13 | Companion: shows, patch sheet (the Starter's addressing), PDF cheat sheet, CSV, `.slapp.json` import/export (0.56) | Built - needs trying on the iPad |
| M14 | Companion -> Titan: patch a show into Titan over the WebAPI (`Patch/SelectManufacturer`... `Fixtures/PatchFixturesToVacantHandles`), select / locate / highlight | Planned - DmxAssignment format and patch read-back unconfirmed |
| M15 | Companion: GDTF import (0.56) | Built - try it with makers' own files. Plot tagging with PDFKit still planned |
| M16 | Send files to the PC, AirDrop style: a Windows shared folder connected in the Files app (iOS's own SMB client), picked once and kept as a security-scoped bookmark; Photos / Files / drag and drop / "Open in TitanDeck" from any app | Built - needs testing against the PC |
| M17 | Wi-Fi tab from the UniFi console's local API (local admin login, no API key or internet): this iPad's AP and signal, channel map with neighbours, quietest channels, AP radios (channel, width, power, utilisation), weak clients, RF scans | Built - needs testing on the show network. Live spectral analysis stays in UniFi (it needs Ubiquiti's cloud) |
| M18 H1 | TitanDeck Host for Windows (`TitanDeckHost/`): one install for the PC side - service, RDP checks and fixes, RDP Wrapper, pairing, files | Built - needs testing on the PC |
| M18 H2 | TitanDeck pairs with the Host (Bonjour + 6-digit code, token in the Keychain), PC health + iPad-allowed fixes, rdpwrap.ini from the iPad, files both ways (Host first, shared folder fallback) | Built - needs testing on the PC |
| M18 H3 | RDP picture presets (Best / Balanced / Weak signal): iPad visual effects (FreeRDP connection type) + PC image quality / graphics mode / 30-60 fps via Host 0.2; Send RDP Wrapper | Built - needs testing on the PC. Signal dashboard and link test next |

## Titan 19 users (found on the desk, 0.43.2)

- `/titan/handles/Users` and `/titan/handles/User` answer 500 "Request for an
  unknown group". `Users/GetUserListMenuItems` answers 500 (a .NET JSON
  object cycle, depth 64). There's no user list over the WebAPI.
- `Users/CurrentUserId` answers 0 and `CurrentUserName` "Operator" for the
  WebAPI. If the deck's selection still doesn't show on the desk, Titan keeps
  a programmer per connection, not per user, and sharing the user can't help.
- The desk link's CITP selection comes through TitanDeck Host, so only a
  paired device gets it; each phone or iPad pairs on its own. Since 0.43.3
  `DeskLink.citpSelection` returns a `Result` (nil when not paired) and
  "not linked" says which of not paired / no answer / CITP off / Titan not
  connected it is (`DeskLink.citpNote`).

## Keys waiting for the desk (0.51.1)

- **Everything for the desk goes through `AppState.enqueue`, in the order pressed**: typed lines, and `job`s (CLEAR, putting
  lights back after Hold for 0%). Never start a Task that reaches the desk beside it: CLEAR did, and overtook lines.
- **Three ideas of the truth, kept apart.** `deck.selectedFixtures` runs ahead (shown at once), `selectedOnDesk` is what the
  desk has (typed and confirmed, or CITP). `PendingLevels` are levels pressed but not confirmed; `programmer` and
  `typedLevels` only change once the desk took them. A refused line takes back its own change and drops the keys that
  counted on it (`dropWhatFollowed`).
- **Hold for 0% is a `DeskHold`**: the fixtures, each one's level, kept until the line that puts them back is confirmed.
  If the selection has changed it names the fixtures, then selects again what was selected (order lost: numbers go sorted).
- **The key-up of a hold is matched to the key that went down** (`DeckSessionController.heldFlash`), never looked up on the page.
- `SelectionEchoes` ignores the deck's own earlier selections coming back late over CITP, and looks again after 3 s.
- **+/- on lights at different levels** is a `SpreadNudge`: a line per new level with its fixtures named, then the selection
  back. Pressed again while it waits, only the newest levels are typed.
- **Levels on their own are sent with the fixtures they're for** (`DeskPress.fixtures`, `HostDeskKeysRequest.selected`), so the
  Host can keep two devices apart. After a line that may or may not have gone in (`selectionUnsure`) they're named by the app.
- **Only `HostError.notTyped` may be sent again by itself** (the Host typed nothing): a refused return is, five times over
  about ten seconds (`putBackAgain`). Anything else may be half on the command line already.
- Known and left: a selection made on the desk while a fade step is being typed (a third of a second) takes that step; "@ 5"
  is 5% or 50% by Titan's setting, so the level isn't known after it; a level held from a cue stays in the programmer.
- The pure parts are tested; `AppState` itself was tried against a stand-in desk outside the repo, never a real Titan.

## Remote bar and the top edge (0.44.3)

- Connecting hides the tab bar, so the safe area's top shrinks and the Remote
  bar moved into the screen's top strip, which iPadOS 26 keeps for its
  swipe-down menu bar: the deck and keyboard buttons stopped answering.
  `RemoteView.topClear` keeps the bar (and the floating deck's space) at least
  `topClearance` (32 pt) below the screen's edge, and the view defers system
  gestures on the top edge. Don't move bar controls back up to the edge.
- That wasn't the cause (0.44.4): the buttons still didn't answer. Now
  `RDPTouchExclusions` holds the bar's controls, the selection strip and the
  floating deck (window coordinates, from `onGeometryChange`), and
  `RDPCanvasView.hitTest` returns nil there so the desktop can't take their
  taps. Keep any new Remote overlay control in it.
- **Desktop size and zoom (0.44.4):** `RDPDesktopSize` (Automatic: iPad-sized,
  834 pt short side, on screens under 700 pt short side) feeds
  `DesktopMapper.sessionSize(for:choice:)`. Zoom is `RDPZoom` (pure, tested) on
  the canvas's `imageLayer` (never transform the view itself: SwiftUI sets its
  frame); touches map back with `RDPZoom.unzoomed`. While zooming, fingers
  go as the mouse and two fingers pinch / move the picture.

## RDP touch (0.44.2)

- `RDPSettings.multitouch` (on by default) sets `TitanRDPOptions.multitouch`,
  which turns on `FreeRDP_MultiTouchInput`: `freerdp_client_load_addins` opens
  RDPEI (built into FreeRDPKit; no FreeRDP rebuild was needed).
- `titan_rdp_touch` queues fingers, and the connection thread sends them with
  `freerdp_client_handle_touch` (ids from 1; FreeRDP treats 0 as a free slot).
  `titan_rdp_touch_ready` is whether `rdpClientContext.rdpei` is up.
- `RDPCanvasView` picks the mode as the first finger lands: real touch while
  the channel is up, else the old mouse mapping (two-finger tap / pan are
  refused in touch mode). Fingers are lifted on resign-active.

## Platform and design decisions

- **Universal app (iPhone + iPad).** Tabs: Remote, Deck (on-screen deck),
  Companion, Settings. Compact width opens on Deck. On iPhone the Remote tab is
  off by default (Settings -> Remote desktop -> "Show the Remote tab"); the app
  opens on the Companion there. That default uses the device idiom on purpose
  (iPhone Duo open is still a phone), unlike layout, which uses size class. While the remote desktop is live the
  tab bar hides; the glass **Menu** button next to the connection pill is the
  way back (Deck / Settings / Disconnect). Connect-on-launch is off by default.
- **Minimum OS is iOS/iPadOS 26.** Use iOS 26 APIs directly, without `#available` checks.
- **Liquid Glass:** standard SwiftUI components get it automatically. Use
  `.glassEffect()` / `.buttonStyle(.glass)` for floating controls (connection
  pill, reconnect overlay). Don't put glass over the RDP framebuffer, with
  one exception the user asked for: the floating deck (0.44,
  `Remote/FloatingDeck.swift`, shown from the Remote bar's deck button),
  a Liquid Glass panel of the deck's keys over the desktop. Its size and
  place are `FloatingDeckLayout` (pure, tested); its keys are `DeckKeyGrid`,
  shared with the Deck tab.
- **Layout by size class, never by device idiom or orientation.** iPhone Duo's
  inner display is regular x regular and ignores supported orientations. Avoid
  `UIScreen.main`. Use the environment, trait collection or
  `windowScene.screen`. Use `ConcentricRectangle` for corner-fitted shapes.
  Testing on the iPhone Duo simulator needs Xcode 27.1. **CI must build with
  Xcode 27.1 or later** (`runs-on: xcode-27` in `titandeck.yml`, 0.42.2): an
  app built with an older SDK opens letterboxed on the Duo's inner display (a
  phone-sized window, black bars, a rotate button), whatever its layout does.
- **iPhone Duo layouts (0.43):** the on-screen deck keeps the profile's
  columns and sizes keys to fit (`OnScreenDeckLayout.grid`, 48-180 pt keys,
  reflowing only when even that won't fit across). Wider than tall with room,
  it's two sides split down the middle with `foldGap` between them (selection
  card and pages leading, keys trailing): Apple says keep controls off the
  fold, except scrolling content. Settings is a `NavigationSplitView` of
  pages (`SettingsView.Page`); the startup checks go side by side when wide.
  The Duo's inner display is regular x regular in both orientations.
- **Network on set:** the iPad reaches the show network through the AirWire,
  USB-C into the hub, so it appears as Ethernet. iPad Wi-Fi should be off on set.
  Don't assume Wi-Fi APIs (SSID etc.) are meaningful on the iPad.
- **Capabilities are added only when a feature needs them:** App Groups
  (iPhone/Watch/widgets sharing), iCloud (M8), Access Wi-Fi Information (on: the
  connection details panel shows the Wi-Fi name and access point; it also needs
  precise Location, asked for only when that panel opens). Add them in
  `project.yml` AND on the app ID in the Apple Developer portal.
- **iOS gives apps no Wi-Fi signal strength.** The details panel shows Titan
  reply times (`LatencySummary`) as the link-quality measure instead.

Not yet verified on real hardware: Stream Deck behaviour and Titan calls have
only run in the simulator/tests. Treat the first on-device run as a test.

## Titan WebAPI (checked against Avolites v19.2 docs)

Base: `http://<host>:4430/titan/script/2/<Namespace>/<Function>?...`
Docs: https://api.avolites.com/19.2/api/

Handle parameters carry a suffix saying how the handle is identified. We use
user numbers, so `handle_userNumber=6` (or `srcHandle_userNumber` where the
parameter is named `srcHandle`). Levels are `level_level=` (absolute, 0-1).

| Action | Path |
| --- | --- |
| Go | `Playbacks/FirePlaybackAtLevel?handle_userNumber=N&level_level=1&alwaysRefire=false` |
| Release | `Playbacks/ReleasePlayback?handle_userNumber=N&fadeTime=0&useMasterReleaseTime=true` |
| Fader level | `Playbacks/SetPlaybackLevel?srcHandle_userNumber=N&level_level=0.5` |
| Macro | `Macros/Run?macroId=<id string>` |
| Keypad digit / @ / Thru | `Command/AppendStringAndPreview?text=7` (or `@`, or `>` for Thru: unconfirmed, desk typing is the main path) |
| Keypad Enter | GET `/titan/get/2/Command/CommandLineText`, then `Command/RunCommand?command=<text>`, then `Command/StartNewCommand` |
| Keypad Clear | `Command/StartNewCommand` if something's typed, else `Programmer/Editor/ClearAll?presets=false&allProgrammers=false` (Titan 19.2 has Programmer.Editor and the old Playbacks.Editor names; prefer Programmer.Editor where both exist). With Keypad types on the desk: Exit if typing, then `Programmer/Editor/ClearSelection?disable=false&clearAllProgrammers=false` on 4430 and the desk link (selection only) |
| Keypad Exit | `Menu/ExitRootOrLatched` |
| Intensity +/- | `Programmer/Editor/Fixtures/IncrementDimmer?value=5&timeDelta=1&shiftEnabled=false` (value assumed to be percent - unconfirmed) |
| Version check | `GET /titan/get/System/SoftwareVersion` |
| Colour temp preset | `GET /titan/handles/Colours`, find the palette whose legend says "3200K", then `Palette/ApplyPalette?handle_titanId=N&usePaletteTimes=false` |
| Layout (workspace) | `Workspace/Apply?handle_userNumber=N`; names from `GET /titan/handles/Workspaces` (group name from community sources) |
| Fire a picked cue | `Playbacks/FirePlaybackAtLevel?handle_titanId=N&level_level=1&alwaysRefire=false` |
| Rig page (0.33) | `Programmer/Editor/Fixtures/ToggleHighlight`, `Selection/Context/Global/PatternNext` / `PatternPrevious` (on Titan 19: the 4430 user's mirrored selection). `TitanAction.toggleHighlight/nextFixture/previousFixture`, main menu RIG (`DeckChoice.openRig`, `Overlay.rig`) |
| Group masters (0.33) | Page 60 faders 1-10 = `/titan/handles/Playbacks` entries with page 59, index 0-9 (`DeckFlow.groupMasters`). Set: `Group/SetGroupHandleFaderLevel?handle_titanId=N&value_level=L&accuracy=1`, else `Playbacks/SetPlaybackLevel?srcHandle_titanId=N&level_level=L`. No documented level getter: the parser takes any "level" key in the handle (not "...match..."), else the deck shows the level it last set. Main menu MASTERS (`openMasters`, `Overlay.masters` / `.masterLevel`) |
| Groups page (0.38, Host 0.17+) | Keypad's Nothing Selected (`MenuTap.groups`) opens `Overlay.groups(set:)`, or `.groupSets` when no set is chosen yet. `DeckGroups` (pages, `Settings` in UserDefaults `deck.groupSets`: names, firstPage = 2, chosen; pure, tested). Set N = `/titan/handles/Groups/<firstPage-1+N>` (0-based page; falls back to "Group"). A group press: recalled through the WebAPI (`AppState.recallGroup`, 0.41; was Host fixture numbers typed on the desk), deck goes to Quick Keys (`.selection`). Settings > Groups page (`GroupSetsSection`) |
| Sync with Prism (0.39, Host 0.18+) | FX tab toolbar / Prism Setup > Prism media. `AppState.syncPrism` -> `GET /api/v1/fx/media?folder=` -> `PrismSync.merge` (pure, tested) into `FXLibraryStore`. Folder = bank number from its name else index + `firstFolder`; File = same with `firstFile` (`PrismSync.Settings`, UserDefaults `fx.prismSync`, 0 or 1 until checked on a real Titan). Matching: same PC path, else your item with the same name / file stem; your title, category and notes are kept. Clips from Prism have `fileName == ""` (`isOnIPad` false, kept on load), `prismPath`, `prismBank`, `prismMissing`. Removing one only takes it out of the library |
| FX: Prism layers (TitanDeck 0.37+, reworked 0.40 with the user, Host 0.17+, Test mode) | The user records per Prism layer a Prism layer fader (clip / play mode / speed / 100%) and a pixel map fader over an FX group, changes the group on the desk, and keeps fixture intensity in their own programmer. `DeckFX.Settings.Layer`: `fixture`, `group` (FX group number), `prismPage/Fader`, `playbackPage/Fader` (pixel map), `levelPage/Fader` (optional, no UI; RUN fires it at full); decodes pre-0.40 settings. Layer page (`DeckFX.LayerKey` order): CLIP (FX library Folder / File via Host `/api/v1/fx/layer`, then `AppState.selectFXGroup`), RUN / STOP latch (`runFXFaders`: `fireHandle` / `releaseHandle`), SELECT FX GROUP and LEVEL (`selectFXGroup`, 0.41: `recallGroup` through the WebAPI by number, `SetDimmerLevel`, and `deck.selectTyped` so Quick Keys act on it; read afresh every time), BRIGHT / SPEED / CONTRAST / SAT (Prism quick settings in the WebAPI user's programmer via the Host), RESET (releases them). USE SEL / ADD / REMOVE and the zone keys are gone (cases and the zone page code kept, unreachable). RUN state follows Titan's playbacks (`DeckFX.running`, ignored 3 s after a press) |
| Cue fade time / desk Clear (TitanDeck 0.32+, Host 0.14+) | When paired with the Host: `POST /api/v1/actions/cue-fade` {titanId, fadeOut, seconds} and `POST /api/v1/actions/clear-selection`, answering `HostTitanAction` {ok, message, steps}. The Host (`TitanRecipes` in Core, `TitanActions` in Service) holds the ways to try and checks them, so **iterate on these in the Host, not the app** (a Host release is minutes; TestFlight is a build). Older Host / unreachable: the deck's own path below |
| Cue fade time | Always on the 4430 client (never the desk link: it would change the operator's editor). `ActionScript/SetProperty?id=Playbacks.Editor.SelectedPlayback&value_titanId=N` (fallback `Playbacks/Editor/SetSelectedPlaybacks?handles_handleList=N`), `Playbacks/TimesEdit/FillTimes?handle_titanId=N` (the desk's Edit Times), `SelectCueByNumber` cue 1, then `ActionScript/SetProperty?id=Playbacks.Editor.Times.CueFadeInTime&value_time=S` (macros: `time:3`; see avosupport.de "Set fade-in time" macro). Then Float, text, JSON bodies last (a JSON body Titan can't read may zero the time). Each checked by read-back, then the cue reopened (FillTimes + select) and read again: OK only if both match (0.31.0 counted a 200 when the time couldn't be read, and the user saw "OK" with the cue still 0). Success detail goes to Recent events. **Experimental** until confirmed on the desk |
| Flash to 0 | `Programmer/Editor/Fixtures/SetDimmerLevel?level=0` (no time, so a faded flash is 20 `IncrementDimmer` steps of -5); back with `ClearSelectedControls?release=true&releaseTime=S` |
| Desk selection (desk link) | `Selection/Context/Global/GetAllSelectedFixtureIds` on Titan's UI WebAPI (TitanDeck port 4434 via the Host, Titan 4433); returns titan ids, mapped with `/titan/handles/Fixtures` |
| Latching GO (Playbacks page) | live: `Playbacks/ReleasePlayback?handle_titanId=N&fadeTime=0&useMasterReleaseTime=true`, else `FirePlaybackAtLevel?handle_titanId=N` |
| Desk selection (Titan 19, CITP) | Host `GET /api/v1/citp/selection`; then `Selection/Context/Global/Clear` + `SelectFixturesFromHandles` on 4430 so the deck's user has the same selection |
| Intensity nudge | `Programmer/Editor/Fixtures/IncrementDimmer?value=` is wheel steps, 4096 = full (`dimmerStepsPerPercent` 40.96), `timeDelta=1` (no acceleration) |
| Flash, no fade | `Programmer/Editor/Fixtures/FlashOut`, then `ClearFlash` |
| Patch address (experimental, off) | 4430 only: `Selection/Context/Global/SelectFixturesFromHandles?handleList_userNumberList=N` (when linked), `Patch/Repatch/SetDmxAddressesFromSelectedFixture`, `GET /titan/get/2/Patch/CurrentDmxAssignment` (format unknown) |
| One page of playbacks | `GET /titan/handles/Playbacks/<pageIndex>` (0-based); without the index, every page |

Notes from the API research (Oct 2026, `api.avolites.com` 19.2 + Avolites
support posts):
- The WebAPI may run as its own user with its **own programmer and
  selection** (avosupport.de). Fixtures selected at the desk then don't apply
  to API calls; what the deck selects ("102 Enter") does. Test on the console.
- `userNumber` in handle JSON may be an object (`userNumbers` / `hashCode`);
  `TitanHandlesParser` reads those shapes too.
- **Keypad typed on the desk (0.45, the user asked for it back):**
  `AppState.keypadOnDesk` (Settings > Desk, on by default) and
  `keypadTypesOnDesk` (on, and a Host is paired or RDP is connected).
  `runKeypadOnDesk`: digits / @ / THRU only build the deck's line
  (`KeypadReadout`); Enter sends `DeskKeys.line` whole in one Host request
  (`typeLine`, a `DeskPress` with `answer`), never key by key. Host 0.19
  answers when its window has typed it, or why not; a failed line restores
  the deck's selection (`deck.restoreSelection`) and shows in
  `KeypadReadoutStore.problem` (`KeypadProblemChip`). `deskDisagrees` checks
  a typed selection against CITP, red only once CITP has confirmed one.
  Never retype through RDP after a Host error (nor by another of the Host's
  ways in, below). Quick Keys type
  "@ level Enter" (`deskLevelKeys`, `rampOnDesk`). Don't go back to sending
  single keys. FX and CCT stay on the WebAPI.
- **Ways in to the desk (0.47, Host 0.21), NOT PROVEN ON A REAL TITAN:** the
  Host can send the same whole lines as Titan's own keys instead of typing
  (its WebAPI's InjectInput, or sACN through Titan's Triggers window: see
  TitanDeckHost/CLAUDE.md). The iPad still only builds lines and posts them to
  `/desk/keys`; the Host keeps the choice, typing by default. Settings > Desk,
  Test mode only: `DeskRoutesSection` ("Find the best way in" tests each by
  selecting a fixture and watching CITP; "Use This One") and `TeachTitanView`
  (one key at a time for Titan's Learn). `Host/DeskRoutes` is the models and
  words (pure, tested), `Host/DeskRoutesStore` asks the Host; 404 = an older
  Host, which only types. The Triggers window's button names are from Titan's
  manual, not seen on the desk.
- **CLEAR is three steps (0.45.1, the user asked: "selection first"),
  `DeckFlow.clearStep`:** a typed line, then the selection (CITP clear of the
  desk's, or `clearSelection(everyUser:)`; levels stay), and only with
  nothing typed and nothing selected the programmers
  (`clearProgrammer(everyUser: true)` typing on the desk, the WebAPI user's
  otherwise). Never selection and programmers in one press again (0.45.0 did).
  So the second Clear has a key, the keypad's Clear is THRU only once a
  number's being typed with nothing selected (`keypadKey(typing:)`).
- **Groups page typed on the desk (0.45.1):** `selectGroup` recalls the group
  on the WebAPI to learn its fixtures (Host `groupFixtures` if Titan doesn't
  number them), then, when `keypadTypesOnDesk` and there's no Titan 14-18
  desk link, types `DeskKeys.selecting` on the desk with `typeLine`
  (pieces of `maxDeskKeys`, Exit if a later piece fails), restores the
  selection on failure and checks it with `deskDisagrees`. Recalled on the
  WebAPI user alone, the desk never had the group.
- **RDP touch suspend (0.45):** `titan_channel_connected` sets RDPEI's
  `SuspendTouch` / `ResumeTouch`; suspended, `titan_rdp_touch_ready` is 0 and
  the canvas uses the mouse.
- **One selection, newest wins (0.44.5):** `DeckSessionController.selectedFixtures`
  is always `keypad.selected`; a change of the desk's selection (desk link)
  goes in with `keypad.select`. The deck's CLEAR, when `deskLink.state` is
  `.linkedViaCitp`, also calls the Host's `clear-selection` (CITP, clear
  only), so the desk and deck don't drift apart: the Host only reports a
  selection when it changes.
- **`DeckProgrammer` (0.44.1):** what the deck set in its WebAPI programmer per
  fixture (levels from keypad "@", +/-, FX SELECT; CCT palettes), shown again
  on reselect (after a live sACN level); the CLEAR that clears the programmer
  (`forgetProgrammer`) empties it. Never the old command-line check. Hold for 0% on a level the deck set goes through
  `SetDimmerLevel` (`levelThroughWebAPI`, steps over the fade): Titan's
  FlashOut doesn't move a programmer level. Otherwise FlashOut / ClearFlash.
- There's no documented way to read a fixture's current intensity from the
  WebAPI, and CITP doesn't seem to carry live levels either (Capture's
  connectivity page lists Titan as Art-Net for DMX, with patch, selection and
  blind preview over CITP; not checked on the desk, and the Host ignores
  CITP's SDMX layer). `IntensityReader` reads it from Titan's sACN through TitanDeck
  Host. **Titan's patch wins (0.45.2)** for which channels are the intensity;
  what was learnt from a nudge (`IntensityLearning`) is only for a fixture the
  patch doesn't know (it used to win, so channels learnt on an old show were
  read on the next). `deckSet(level:)` after every level the deck sets at once
  (not flashes or fades; a failed key cancels it): 3 s on, a reading that
  isn't within `followTolerance` isn't shown or used until one does follow (a
  master below full, a programmer fade, the wrong channel made "-10%" go up).
  `whyNotLive` says why there's no live level, on the Deck tab's selection
  card; the Remote strip shows a remembered level fainter with a clock.
  **With Host 0.20+ the Host tracks levels (0.46):** `readFromHost` polls
  `GET /levels?users=` for the whole selection (`levels`, `spread`), and
  `willSet(level:fixtures:)` goes to the Host **before** a level is typed
  (keypad "@" lines and nudges, not flashes or fades) so it can learn that
  fixture type's dimmer channel. A 404 means an older Host: everything
  above is then done on the iPad as before. The user's rig: fixtures on
  universes 12 and 17, some lines on the DMX sockets only (those can't be
  heard without sACN on the line too).
- **Desk link** (`App/DeskLink.swift`): port 4430 is its own user with its own
  programmer and selection (Avolites, 2021: selection is "just handled in the
  user interface"). `webapi.enabled` in Titan's .exe.config (Titan 14+,
  documented for all consoles in v17.0) starts a WebAPI inside Titan's UI that
  shares the operator's selection and programmer. TitanDeck Host turns it on
  at 4433 and proxies it on 4434. While linked, `AppState.fire` sends deck
  actions there. **Never send Patch calls to the desk link** (Titan's Patch
  menu holds the programmer); the Host proxy refuses them too.
- **Titan 19.2's WebAPI** only takes the calls TitanDeck uses (keypad, Clear,
  Exit, fade times, workspaces) with `webapi.pre19Compatibility` = true in
  `WebAPI\<version>\WebAPIService.dll.config`; otherwise HTTP 500 (playbacks
  still fire). TitanDeck Host 0.9 checks and fixes it. `TitanClient.errorText`
  keeps Titan's error body for Recent calls.
- **Everything through the WebAPI (0.41, the user asked):** typing on the desk
  glitched (missed keys, once every fixture selected at 100%), so
  `AppState.keypadTypesOnDesk` is always false and the switch is gone.
  `AppState.runKeypad`: digits / @ / THRU / Exit only build the deck's line;
  Enter parses it (`DeskKeys.typedFixtures`, `typedLevel`, two-digit levels
  only) and does `selectFixtures` + `Programmer/Editor/Fixtures/SetDimmerLevel`;
  Clear clears the line, then `clearSelection` + programmer. Groups page and
  FX group: `AppState.recallGroup` (WebAPI `RecallGroupNumeric`, `RecallGroup`,
  `RecallGroupById` until something's selected), fixture numbers read back
  (`selectedFixtureIds` + fixture handles) for `deck.selectTyped`; FX sets
  `SetDimmerLevel`. Intensity, flash and RIG take the old WebAPI paths. On
  Titan 19 that's the 4430 user's own programmer, not the desk's. Host 0.18.2
  puts the 4430 selection back as it was after FX / group actions (it used to
  put the desk's). Don't bring desk typing back without the user asking. The
  notes below describe the unused typing code.
- **Sharing the desk's user (0.42, experimental, untested on a desk):** Titan
  keeps a programmer per user (manual: "Each user (including remotes) has
  their own programmer"); the 4430 WebAPI is its own. Settings > Share the
  desk's user (`SharedUserSection`, `AppState.sharesDeskUser` /
  `sharedUserId`): `Users/SetUser?userId=` to the desk's user, re-applied
  whenever the heartbeat comes back (Titan forgets it), `Users/CurrentUserId`
  / `CurrentUserName` read back; off sets the WebAPI's own user back
  (`ownWebAPIUser`, remembered before the first switch). User list (0.42.1):
  `/titan/handles/Users` (`TitanUsers.fromHandles`), as the user found
  Titan didn't answer `Users/GetUserListMenuItems`, which is the fallback
  (shape undocumented `TitanUsers.parse` reads
  any JSON id + name); a typed Titan id is the last resort. TitanUsers.swift
  is in the Watch target, as TitanClient uses it.
- **Keypad types on the desk (unused since 0.41)** (`DeskKeys`, `AppState.typeOnDesk`,
  `deck.keypadTypesOnDesk`): keypad actions become Titan's PC keyboard shortcuts
  (number keys, number-pad * = @, / = Thro, Enter, Esc = Exit),
  typed by the Host window (`POST /api/v1/desk/keys`) or over RDP, so they reach
  the desk's own command line. On the default keypad, Clear shows as THRU
  (`.keypadThro`, `DeckFlow.keypadKey`) while a number's being typed with
  nothing selected;
  `KeypadBuffer` turns "1>10 Enter" into a selection of 1-10. **Never Alt or
  any modifier from the app:** Alt+C for Clear left the desk's own Clear and
  wheels dead (0.24), and Titan 19 ignored Alt+C (Host 0.14) and RIG's
  Alt+arrows (0.35). RIG on the desk (0.36, desk linked): FIX +1 / FIX -1 type
  the next fixture of the selection by number and ALL types the selection back
  (`AppState.rigKeys`, `DeskKeys.selecting`, "10 THRU 20 AND 25 Enter"); HI
  LIGHT stays on the WebAPI user, which follows the desk's selection. On Titan 19 the paired Host does CLEAR: since Host 0.15 an
  empty CITP selection, only with a desk selection (see TitanDeckHost/CLAUDE.md).
  Clear types Exit if something's typed, then
  `TitanClient.clearSelection` on the 4430 client AND the desk link client
  (`Programmer/Editor/ClearSelection?disable=false&clearAllProgrammers=false`,
  falling back to `Selection/Context/Global/Clear`): the user wants the deck's
  CLEAR to clear the desk's selection, never the programmers. 0.26-0.28 also
  cleared every programmer; 0.29-0.30 only cleared the 4430 user's selection
  (did nothing on the desk). Titan 19 (CITP, no UI WebAPI): 4430
  `ClearSelection?clearAllProgrammers=true` (every user's selection), then
  `deskLink.selection` (CITP) must go empty within 1 s, else a red key.
  **Desk typing latency (0.34):** presses wait in `AppState.deskPresses` and
  everything pressed while a request is on its way goes in the next one
  (`typeWaitingPresses`, up to `HostClient.maxDeskKeys`); desk keys have their
  own `URLSession` (`keysSession`) so they never queue behind slow Host calls.
  CLEAR keeps its place in the order (later keys wait, so it can't clear their
  selection), so keep CLEAR quick: Host 0.15 answers within about 1 s and no
  longer tries the WebAPI clears after a CITP clear. Keys used to queue behind
  a failing CLEAR's 2 s checks and fallbacks and showed on the desk 3-15 s late.
  **Flash fades on the desk (0.35):** Titan's keyboard has no fade time, so a
  hold-for-0% with a fade (`FlashFadeRule`) is typed as levels in steps
  (`DeskKeys.rampSteps`, about 3 a second, at most 12; `AppState.rampOnDesk`).
  0.23-0.34 typed "@ 0 Enter" at once and the fade was ignored. **Never type
  fast runs of levels:** a missed "@" or Enter turns a level into a fixture
  number ("@ 64 @ 48" = fixture 64), which selected stray fixtures (0.35-0.37).
  `DeskKeys.coalesced` (and the Host's `DeskKeys.Coalesce`) keep only the
  newest of back-to-back "@ n Enter"; the Host types keys held 35 ms, 30 ms
  apart, 90 ms after Enter.
  **Master levels (0.36):** Titan has no getter for a fader's level; MASTERS
  reads each master with `Masters/ConnectToMaster` (on the 4430 user), `GET
  Masters/ConnectedMasterLevel`, `Masters/DisconnectMaster`
  (`TitanClient.masterLevel`); what can't be read goes in Recent events. +/- nudges are current level + nudge (`DeskKeys.nudged`), from
  `currentLevel` (typed in the last 2 s, else sACN live level, else the level
  last typed for the same selection); unknown = refused, never the WebAPI
  wheel. Typing is serial (one Task chain). The WebAPI user
  mirrors the keypad selection so intensity keys still work. Keep the key names
  in step with `TitanDeckHost/src/Core/Titan/DeskKeys.cs`.
- **Desk-typed levels** (`AppState.deskLevelKeys`): with the keypad typing on
  the desk, intensity nudges and Hold for 0% type `@ level Enter` on the desk
  (`DeskKeys.level`), from `deck.liveLevel` (or the level just typed, for 2 s);
  unknown level = the WebAPI as before. 1-9% go as two digits ("@ 0 5"):
  Avolites reads one digit as tens ("@ 5" = 50%). They need
  `deck.selectedFixtures`: anything the deck types to select (a Groups page
  group) must also call `deck.selectTyped`, or the keys fall to the WebAPI. IncrementDimmer accelerates when the
  wheel turns fast, so `TitanEndpoints.wheelSeconds` keeps it at 10 steps/s.
- **Selection strip**: `DeckFlow.selectionTexts` (Remote screen top bar, the
  longest that fits via ViewThatFits), `selectionStrip` (Quick Keys keys 9-11,
  `DeckChoice.selectionStrip`, a tap pages on), `compactSelection` (keypad Menu key).
- **Apple Watch (0.46.1):** `WatchBridge.shared.activate()` runs from the app delegate's
  `didFinishLaunching`, not from `AppState.start()` (which only runs once a view appears): the Watch wakes
  the iPhone app in the background, and with nothing listening the Watch fell back to direct HTTP, which
  failed on the user's Watch with the App Transport Security error although the Watch's Info.plist allows
  local networking (why isn't known; direct is still the last resort). Woken like
  that, the bridge uses a `TitanClient` for the saved Titan host. `WatchCommand.titanId` fires a cue by
  Titan's id (`fireHandle` / `releaseHandle`); the list is `DeckCues.watchCues` (pure, tested), sent with the
  host in one application context (`WatchCue`, at most 60) and kept in the Watch's UserDefaults. The Watch
  target compiles only the files listed in `project.yml`, so `WatchCue` lives in `WatchCommand.swift`.
- **Through TitanDeck Host** (`AppState.titanViaHost`, `titan.viaHost`): the
  shared `TitanClient` uses port 4436 (`TitanEndpoints.viaHostPort`), the
  Host's logged pass-through to 127.0.0.1:4430. App Intents and the Watch still
  go straight to 4430.
- **Slate Book** (`Slate/`: `SlateStore`, `SlateBookView`, pure `SlateText`;
  Host 0.13 `GET/POST /api/v1/slate...`): the Host logs the look (every
  universe of Titan's sACN) per slate and take (UK style: slate per setup,
  letters skip I/O) with D/N and FX, and changes once the output settles
  (moving channels ignored). The deck's Slate page is a built-in overlay
  (`DeckFlow.slatePage`, `.slate(returnTo:)`), reached from the main menu's
  SLATES key (`DeckChoice.openSlates`); its keys are `DeckChoice.slate*`, so
  they never appear in the key editor. Phase 2 (planned): record each slate
  as a Titan cue on playback page 1 for one-tap recall.
- **Desk selection over CITP** (Titan 19, where the 4430 WebAPI is a separate
  service and the UI WebAPI doesn't exist): TitanDeck Host 0.9 joins Titan as
  a CITP visualiser and serves `GET /api/v1/citp/selection`
  (`HostCitpSelection`: enabled, linked, peer, fixtures as user numbers).
  `DeskLink.tick` asks the Host first; while it's linked over CITP the state is
  `.linkedViaCitp`, the deck's own 4430 user selects the same fixtures
  (`TitanClient.selectFixtures`), and `commandClient` stays nil (commands go to
  4430). It's a full feature on the Host (0.11+): on in Test and Show.
- Keypad levels: `@ @` = full; `@ 5` is 5% unless the user setting Channel
  Levels is "Set In Tens" (`GET /titan/get/2/UserSettings/SingleDigitLevels`).

The original build plan had wrong parameter names (`userNumber=`, `level=`,
`bool=`). Don't reintroduce them. Titan versions before v12 use different
syntax. Add new actions as new `TitanAction` cases plus a `TitanEndpoints`
mapping and a test, and never rename existing cases: they're saved in profile
JSON.

## Deck orientation

Profiles store keys by *logical* index - as you look at the deck. `DeckGeometry`
maps those to the hardware's landscape key numbers and says how far to turn
key images. Never index hardware keys with profile indices directly.

## Stream Deck Kit (streamdeck-kit-ipad 1.3.x)

- `StreamDeckSession.instance.setUp(stateHandler:newDeviceHandler:)`, called once.
- Key presses: `device.inputEventHandler = { event in ... }`, matching
  `.keyPress(index:pressed:)`.
- Drawing: `device.setKeyImage(UIImage, at: index)`, sized to
  `device.capabilities.keySize`.
- Needs the `com.apple.developer.driverkit.communicates-with-drivers`
  entitlement (set in `project.yml`), the Elgato Stream Deck Connect app on the
  iPad with its driver enabled, and an M1-or-newer iPad. Events only arrive while
  the app is in the foreground.
- Check the package source before trusting any other method name. The API has
  changed between versions.

## FreeRDP

- `FreeRDP/fetch.sh` must run before `xcodegen generate` on a fresh clone: it
  downloads the prebuilt FreeRDPKit matching `FreeRDP/versions.env` + `build.sh`
  into `Vendor/`. CI builds and publishes a package (GitHub release
  `freerdpkit-<version>-<hash>`) whenever that recipe changes. That build takes
  30-60 minutes.
- Swift never calls FreeRDP directly - only through `Remote/Bridge/titan_rdp.h`.
  The bridge runs FreeRDP on its own thread, queues input, and copies frames
  under a lock. Keep it that way.
- Static builds need `CHANNEL_REMDESK=OFF` (FreeRDP 3.32 link bug).

## Build, test, ship

- No Stream Deck in the iPad Simulator? Settings -> "Show virtual Stream Deck"
  (every build, TestFlight included) opens Stream Deck Kit's virtual deck. It
  goes through the same code path as real hardware.

- Testing is on the real Titan now: Fake Titan (Host) and `fake_titan.py` were
  removed in Host 0.11.0. Don't bring them back. The Host's Titan log shows
  every call that goes through it.

- **Test / Show mode** (`SettingsKeys.showMode`, Settings > Mode): Show hides
  test tools in Settings and forces experimental features off. Anything new
  that's only for testing goes behind `!showMode` too; the TEST badge
  (`Support/ModeBadge`) shows in Test mode.

- **Versions and changelog:** `CHANGELOG.md` is the release notes. Every change
  that goes to `main` adds an entry at the top (`## 0.MINOR.PATCH - YYYY-MM-DD -
  Title`, then `- ` bullets, plain enough for the TestFlight app) and bumps
  `MARKETING_VERSION` in `project.yml` to match (`ChangelogTests` fails
  otherwise). MINOR for features, PATCH for fixes; 1.0 when it's show-ready. The
  build number is the CI run number. The app shows the notes (Settings > About >
  What's New, and once after an update) and the TestFlight job copies the top
  entry into "What to Test" (`Tools/testflight_notes.py`).

- Unit tests: run the `TitanDeck` scheme's tests (Cmd-U) on an iPad simulator.
- GitHub Actions (`.github/workflows/titandeck.yml`) regenerates the project,
  builds and runs the tests on every push touching `TitanDeck/`. Pushes to `main`
  also upload to TestFlight (setup in `docs/TESTFLIGHT_SETUP.md`).
- Run the tests before calling something done. If a change can't be tested in
  the simulator (Stream Deck hardware, the real Titan PC), say so plainly.

## House rules

- Use regular hyphens, never em dashes, in code, comments, strings and docs.
- Match the surrounding code's style and comment density.
- Work on a branch, not `main`. Commit with a clear message, then push.
- Pull before starting (Source Control -> Pull), because other Claude sessions
  also work on this repo.
- Don't put secrets (Titan/RDP passwords, App Store Connect keys) in code or
  git. The RDP password goes in the Keychain (M6).
