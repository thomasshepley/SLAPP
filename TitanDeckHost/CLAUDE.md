# TitanDeck Host - notes for Claude

The Windows companion to TitanDeck (the iPad app in `../TitanDeck`). One
install on the Titan PC that keeps Remote Desktop working, pairs with
TitanDeck and moves files both ways. The owner is a lighting tech, not a
Windows developer: plain English in the UI, short explanations in chat.

## Layout

```
TitanDeckHost/
├── Directory.Build.props   version (keep in step with CHANGELOG.md) + shared settings
├── src/Core/      net8.0, platform-neutral, unit tested on any OS:
│                  PairingStore, RdpWrapIni, RdpDiagnosis (facts -> plain-English checks
│                  with fixes), SafeFileName, API messages (Api/Messages.cs),
│                  sACN (Sacn/: E1.31 packet parser + DmxUniverses merge store),
│                  TitanUiConfig (Titan's UI WebAPI config, checklist line, proxy allowlist),
│                  TitanLog (every Titan call, polls counted), Update/HostUpdate (GitHub releases),
│                  TitanPatch (patch report CSV/XML/HTML), TitanPersonality + PersonalityLibrary (.d4),
│                  Citp/ (CITP packets, PINF/FSEL/CAEX codecs, CitpAllowlist, CitpSession),
│                  Slate/ (SlateNumbers, LookDiff, LookWatcher, SlateBook),
│                  TitanRecipes (the ways TitanDeck's cue fade / Clear are tried on Titan 19),
│                  DeskRoutes (ways in to the desk's keypad: choice, router, self test's thinking),
│                  TitanInputs / TriggerKeys (the keys by WebAPI / by sACN), Sacn/SacnKeyStream
├── src/Service/   net8.0-windows Windows service (LocalSystem): Kestrel API on
│                  0.0.0.0:4431 (paired iPad) and 127.0.0.1:4432 (the Host window),
│                  WindowsProbe (reads the PC), Fixer (applies fixes), Advertiser (mDNS),
│                  SacnListener (joins sACN multicast on every adapter, port shared),
│                  DeskLink (finds/edits Titan.dll.config / .exe.config, /titan proxy on 0.0.0.0:4434),
│                  HostUpdater (checks GitHub every 6 h, downloads + verifies the installer),
│                  PatchReader (newest patch report + personalities),
│                  CitpService (CITP visualiser: UDP 4809 PLoc, TCP 4435; Test and Show),
│                  SlateService (Slate Book from sACN, Data\SlateBook\<day>.json),
│                  TitanActions (runs TitanRecipes on 4430, checks each, POST /api/v1/actions/*),
│                  DeskRouteService + SacnKeySender (ways in to the desk, Data\deskroutes.json)
├── src/App/       net8.0-windows WPF tray app + dashboard; talks only to 127.0.0.1:4432
├── tests/Core.Tests/  xunit
└── installer/     Inno Setup script
```

## Rules

- **Updates (0.14.2):** the installer closes the window app with `TitanDeckHost.exe --quit` (named events
  `Local\TitanDeckHost.App.Quit` / `.Show`; a force-kill leaves a dead tray icon), stops the service and
  waits for Stopped (PowerShell, 30 s) before taskkill, `CloseApplications=no`, then `net start` (waits).
  The service must stop fast: `HostOptions.ShutdownTimeout` 5 s, and long-polls (`/local/desk/keys/wait`)
  end on `ApplicationStopping`. With the service down, the window's Start the service button runs
  `net start TitanDeckHost` elevated (UAC), as Update runs the installer: the one admin step the window asks for.
- **The window says what's actually wrong with the service (0.19.1), never just "isn't running".** Reported three
  times with Windows showing the service running, cause never pinned down. `MainViewModel.Refresh` now asks
  `/local/ping` (no work behind it), then `/local/status`, then Windows (`ServiceController`), and
  `ServiceHealth.Diagnose` (Core, tested) words it: stopped (Start the service), running but not answering
  (Restart the service, with the reason in brackets), starting, not installed, or answering but the checklist
  didn't come back (the rest of the window still works). Don't collapse these back into one message.
- **Calls that stay on this PC use `LocalHttp` (0.19.1)**: `UseProxy = false`, 3 s connect. The window to the
  service, and the service to Titan on 127.0.0.1. A plain `HttpClient` asks Windows to auto-detect a proxy,
  again every 2 minutes, which can stall a call for seconds on a show network with no DNS (a keypad line is
  refused after 2 s). Only GitHub calls (`HostUpdater`, RDP Wrapper download) keep Windows' proxy settings.
- **The status is one reading at a time** (`SharedAnswer`, kept 2 s, `Forget()` after a fix or a mode change), and
  the window never starts a refresh on top of one still running.
- **Levels are tracked on the Host (0.20)**: `Core/Levels/LevelTracker` (pure, tested) + `Service/LevelService`.
  `GET /api/v1/levels?users=` gives each fixture's level or a plain-English `why`; `POST /api/v1/levels/expect`
  is TitanDeck saying "these fixtures are about to go to this level", which starts a 6 s watch of those fixtures'
  own channels (`LevelLearning.Arrived`): the channel that gets there is the dimmer for that **fixture type**
  (`TypeKey`: model|mode|channels), kept in `ProgramData\TitanDeck Host\levels.json`. Order: learnt on this rig,
  then Titan's personality, then a one-channel fixture's only channel. The watch also finds a DMX line sent on
  another sACN universe number. `LevelService.Listen` joins every universe up to the patch's highest line: before
  0.20 only 1-4 plus ones asked for, so nothing on universe 17 was ever heard or learnt. Titan gives no levels
  over the WebAPI or CITP; a line on the DMX sockets only can't be heard at all.
- **CITP's four jobs each restart themselves (0.20.1)**: `CitpService.KeepGoing` around Hear, Announce, Accept and
  ConnectOut. Before, they sat under one `Task.WhenAll`, so one that faulted (a socket error after sleep or a
  network change) was never noticed while Accept ran on: the card said "Waiting for Titan to connect" for days.
  Accept owns its listener; Hear rejoins adapters every 30 s; `_problems` is per job. Titan links inbound when it
  hears the Host's PLoc and lists it under Patch > Active Fixtures > CITP Visualisers (Titan's manual), never in
  DMX Settings ("Visualiser DMX" there is the built-in Capture). Titan's manual: CITP is UDP 4809, multicast
  224.0.0.180, then TCP.
- **Titan's visualiser feed (0.20.1)**: `LiveDmxListener` on UDP 5584, groups 239.184.hi.lo ("LiveDMX" in the
  manual's Ports used by Titan: "used for internal Visualiser DMX data"). Packet layout undocumented: tried as
  sACN (`SacnPacket.ParseData`) into its own `DmxUniverses`; unreadable ones are sampled into the Titan log as hex
  (who "LiveDMX"). `LevelService.Universe` uses sACN first, then the feed, only when `FeedMatch.Offset` (Core,
  tested) lines its universe numbers up with sACN's (same, or one out); a checked match is kept. **Not seen on a
  real Titan yet**: whether it's heard at all off the PC's loopback, and its layout, are unknown.
- **Personalities:** `PatchReader.PersonalityFolders` looks for `FixtureLibrary` / `Personalities` up to 4 folders
  under `Avolites` in Program Files, Program Files (x86) and ProgramData (Titan 19 nests by version). On the
  user's Titan 19 PC (16 Nov): 21,062 personalities found, intensity channel known for 330 of 396 fixtures.
- **Anything that needs admin happens in the service**, never the window app.
- **The iPad's API is paired.** Only `/api/v1/hello` and `/api/v1/pair` work
  without a token; match them exactly. Fixes that weaken the PC (Defender
  exclusion, network profile, installing RDP Wrapper) are PC-only:
  `Fixer.AllowedFromIPad`.
- **File names from the iPad go through `SafeFileName.Clean`.** No exceptions.
- **Each probe fact fails on its own** (`WindowsProbe.Try`), so the checklist
  still shows when one thing can't be read.
- **RDP Wrapper binaries are never bundled.** Defender flags them, which would
  quarantine the installer. Only `rdpwrap.ini` ships (fetched at build time from
  github.com/sebaxakerhtc/rdpwrap.ini). The binaries are the official v1.6.2
  release only (`RdpWrapperRelease`, pinned SHA-256): downloaded by Install, or
  sent by the iPad to `rdpwrap/package`. Any other zip is ignored.
- Picture quality (`RdpServerQuality`) writes ImageQuality / GraphicsProfile
  policies and DWMFRAMEINTERVAL. The iPad's FreeRDP has no H.264, so the AVC
  policies are deliberately left alone.
- The API shapes are shared with `TitanDeck/Sources/Host` (iPad side). Change
  both together; bump `Protocol.ApiVersion` for breaking changes.
- Plain HTTP on the show network for now (isolated network, paired tokens).
- **sACN:** Titan sends sACN multicast only (no unicast; this rig doesn't use
  Art-Net). `SacnListener` binds 5568 with ReuseAddress and relies on Windows
  looping Titan's multicast back to local sockets. Not yet tested on a real
  Titan PC: if Titan holds 5568 exclusively, `/api/v1/dmx` reports the problem.
  Paired endpoints: `GET /api/v1/dmx` (summary) and
  `GET /api/v1/dmx/{universe}?start=&count=` (levels 0-255). Asking for a
  universe starts listening to it.
- **Desk link:** Titan's WebAPI on 4430 is its own user (own programmer and
  selection). `webapi.enabled` in Titan's settings file (Titan 19: `Titan\<version>\Titan.dll.config`,
  .NET 8; older: `Titan.exe.config`) starts a second WebAPI in
  Titan's UI that shares the operator's selection; TitanDeck uses port 4433 for
  it (4431 is ours) and the Host proxies `/titan/...` on 4434 to
  127.0.0.1:4433. `TitanUiConfig.ProxyAllows` is an allowlist and refuses
  anything with Patch in it: never let the iPad drive the operator's Patch
  menu. Enabling edits Titan's file, so it's PC-only (not in
  `Fixer.AllowedFromIPad`); only files that already contain `webapi.enabled`
  are touched, each backed up as `*.titandeck-backup` first. If a config already
  has it enabled on 4430 (Titan's normal WebAPI port), that's the desk's own
  WebAPI: the proxy targets 4430 (`TitanUiConfig.TargetPort`), the checklist
  says nothing to change, and `Enable` refuses to move it. Titan 19 runs the 4430
  WebAPI as a separate service (`WebAPI\<version>\WebAPIService.dll.config`,
  same keys): it's its own user and never sees the desk's selection, so only
  `Titan.dll.config` / `Titan.exe.config` are read (`IsSettingsFileName`).
- **Accounts with no password** (`RdpFacts.BlankPasswordsCanSignInRemotely`, checklist id
  `blankpassword`, always Ok since the Host can't see whether the account has a password):
  `AllowBlankPasswordSignIn` / `LimitBlankPasswordSignIn` set `LimitBlankPasswordUse` in
  `HKLM\SYSTEM\CurrentControlSet\Control\Lsa` to 0 / 1. PC only: 0 weakens every network sign-in.
- **Titan 19 WebAPI** (`WebApiServiceConfig`, checklist id `webapi19`): Titan 19.2's
  WebAPI service only takes the pre-19 calls TitanDeck uses with
  `webapi.pre19Compatibility` = true (19.2 release notes). `DeskLink` finds
  `WebAPIService.dll.config` alongside Titan's own settings files;
  `FixAction.EnableWebApiCompatibility` (PC only) backs it up, turns it on and
  restarts the Windows service whose ImagePath contains WebAPIService, if any.
- **Desk keys (unused by TitanDeck 0.41+, which does everything through the
  WebAPI; kept for older iPads)** (`Core/Titan/DeskKeys`, `DeskKeyQueue`, paired `POST /api/v1/desk/keys`,
  window long-polls `GET /local/desk/keys/wait`, `App/DeskTyper` SendInput with
  scan codes): the deck's keypad typed on the PC for Titan, which captures the
  keyboard. Only `DeskKeys.All` keys can be typed (never letters); refused when
  the window isn't polling or Titan isn't running; keys older than 2 s dropped.
  Keep `/desk/keys` instant: `WindowsProbe.IsTitanRunning` answers from its
  last look and refreshes in the background (walking every process took a
  while), and CLEAR (`TitanActions.RunClear`) answers as soon as the CITP clear
  is out, with no WebAPI clears after it, because the deck's keys after CLEAR
  wait for it. Titan clears the desk but doesn't send the empty selection back
  to a visualiser, so `CitpSession.ClearSelection` empties the Host's copy
  itself (0.15.2; before, TitanDeck kept showing the old selection).
  Linked, CLEAR is always sent (0.21.1): the Host's copy can be wrongly empty
  (no user number, not in Titan's list, link just back), so never answer
  "already clear" from it. It doesn't wait for the lock a cue fade holds.
  If Titan ever runs elevated, SendInput from the (non-elevated) window can't
  reach it (UIPI): the iPad falls back to typing over RDP. **Never Alt or any
  modifier.** Titan 19 ignores its Alt shortcuts from this PC's keyboard: 0.11
  typed Alt+C for Clear key by key and the desk's own Clear and wheels died;
  0.14.1-0.14.3 typed it as one burst and it didn't clear; 0.15.1's
  Alt+Right / Alt+Left / Alt+Down for RIG did nothing. CLEAR goes over CITP
  (below) since 0.15; RIG's FIX +1 / -1 type fixture numbers (TitanDeck 0.36).
- **FX (0.16, Test mode only; `FxRecipes`, `TitanActions.Fx.cs`):** Prism
  layers are Titan fixtures ("Layer 1", "Layer 2"; Dimmer, XY, Colour Adjust,
  Gobo: Folder / File / Playmode / Speed). `POST /api/v1/fx/layer` selects the
  layer fixture on the 4430 user and `SetControlValueByName` (into its
  programmer; the user agreed, with RELEASE = `ClearSelectedControls`).
  `POST /api/v1/fx/group` changes a pixel map's group (a pixel map follows
  its group): members read by `RecallGroupNumeric` + `GetAllSelectedFixtureIds`,
  then `ReplaceGroupOnHandle` (else `StoreGroupReplace`), read back to check;
  never emptied. `GET /api/v1/fx/probe` asks `GetControlIdFromName` for each
  name. Every FX action puts the 4430 user's selection back to the desk's
  (CITP). 409 in Show mode.
- **The 4430 selection is kept (0.18.2):** FX and group actions read the
  WebAPI user's selection first (`KeepSelection`) and put exactly that back
  (`PutBackSelection`), as TitanDeck 0.41 works through it; only if it
  couldn't be read do they fall back to the desk's (CITP), as 0.16-0.18.1 did.
- **Groups (0.17; `TitanActions.Groups.cs`):** `GET /api/v1/groups/{titanId}/fixtures`
  recalls the group on the 4430 user (`FxRecipes.RecallGroupWays`, 0.18.1:
  `RecallGroup?handle_titanId=`, then `RecallGroupById?groupId=`,
  `RecallGroupNumeric?userId=` with the iPad's `?number=`, `RecallGroups`,
  until one selects something: a group of groups selected nothing by handle),
  reads `GetAllSelectedFixtureIds`, and numbers them from CITP's FixtureList
  (`CitpService.UserNumbers`, assumes CITP fixture ids are Titan ids) or
  `/titan/handles/Fixtures` (`FxRecipes.FixtureNumbers`). Unnumbered
  fixtures are left out and counted in the message (0.18.1; refused only if
  none is numbered). Puts the 4430 selection back. Show mode too.
- **Prism media (0.18; `PrismLibrary` in Core/Prism, `PrismMediaFinder`):**
  `GET /api/v1/fx/media?folder=` for the iPad's Sync with Prism. Prism's
  project format is undocumented and unseen, so `PrismLibrary.Parse` reads
  any JSON or XML generically: the innermost lists whose entries point at
  media files (directly, in a nested object, or by a media id) are banks,
  preferring lists under a "bank" / "playlist" key; XML becomes objects
  (attributes, children as lists by name, "_text"). `FromFolder` reads a
  media folder (subfolder = bank, leading digits = numbers). The finder
  scans `Documents\Avolites\Prism`, AppData and ProgramData Avolites\Prism
  (exported banks in Playlists only as a last resort), newest file wins,
  and lists every candidate in the steps: ask the user for those steps when
  it picks the wrong file. Read only, any mode.
- **Cue fade checks must read the cue, not the editor** (0.15.1): Titan's
  `Playbacks.Editor.Times.*` read back whatever was just set even when the
  cue kept 0 (0.14-0.15 reported OK wrongly). `TitanActions.ReadFromCue` lets
  go of the cue (`CueSelection/Clear`), opens another playback
  (`TitanRecipes.OtherPlayback`) and then the cue again before reading.
- **Patch from CITP** (`Core/Citp/CitpPatch`, `PatchReader.UseCitp`): Titan's
  CAEX FixtureList (read only, asked for again after a FixtureModify) becomes the
  patch, so live levels need no report. Universe/channel are taken as 0-based
  only if a patched fixture sits at 0 (the spec doesn't say). Newest of CITP,
  the Reports folder and a picked report wins.
- **Pass-through** (port 4436, `DeskLink.PassThrough`): `/titan/...` to
  127.0.0.1:4430, logged as "TitanDeck - WebAPI" with Titan's error text. It's
  the same API the iPad could call directly, so nothing is refused; Patch calls
  are flagged in the log.
- **Network for TitanDeck** (`NetworkChoice`, Data\network.json, `GET/POST /local/network`;
  pure choice logic in `Core/Net/NetworkAdapters`): with an adapter picked, the
  `Advertiser` restarts mDNS on that NIC only, with only its IPv4 in the A
  records and in a TXT `address` (the iPad prefers it). Kestrel still listens on
  every adapter. A missing/unplugged choice falls back to every adapter.
  (Makaretu's MulticastService needs an IPv6 socket, so mDNS fails in IPv6-less
  Linux containers; fine on Windows.)
- **Test / Show mode** (`HostModeStore`, Data\mode.json, `GET/POST /local/mode`,
  also `mode` in `/status`): Show refuses `PatchReader.AskTitan` and the
  window hides it. CITP isn't a test tool: it carries on in both modes. New test-only
  tools must check `HostModeStore.IsShow` the same way.
- **CITP** (`Core/Citp`, `CitpService`; a full feature since Host 0.11.0,
  works in Test and Show, off by default, Data\citp.json; `GET/POST /local/citp`, paired `GET /api/v1/citp/selection`):
  Titan 19's WebAPI can't see the desk's selection, so the Host joins Titan as
  a CITP visualiser ("TitanDeck Host") and hears CAEX FixtureSelection (or FSEL).
  **Titan auto-applies patch changes from a visualiser, so the Host must never
  send FixtureList, FixtureModify, FixtureRemove, FixtureIdentify, FPTC
  (Ptch/UPtc/SPtc), FSEL Sele, SDMX, or a selection with any fixture in it.**
  `CitpAllowlist` only lets PINF PLoc/PNam, CAEX EnterShow, LeaveShow,
  FixtureListRequest and NACK out, plus (user's call, Host 0.15, for TitanDeck's
  CLEAR) an EMPTY selection: CAEX FixtureSelection and FSEL DeSe whose payload is
  exactly `00 00` (count 0). It can clear, never select. `CitpSession` sends
  everything through `CitpAllowlist.Check`. Never widen it further. Every request from Titan (FixtureListRequest,
  ShowSyncVersion, live view...) gets NACK reason 3 (refused), answering its
  RequestIndex. Titan's FixtureList maps its fixture ids to user numbers
  ("Channel"); without one the ids are taken as user numbers and flagged as a
  guess. Only peers on this PC can link (TCP from other PCs is refused); PLoc
  goes out with TTL 1. The multicast listener only runs while it's switched on,
  so it can't take 4809 from Titan by default. Byte
  layouts: CITP spec (bitbucket.org/lars_wernlund/citp) and Capture's CAEX
  spec G; tests in `CitpTests`. Every message goes to the Titan log as `CITP`.
  Titan opens several TCP links and retries refused ones, so up to
  `CitpService.MaxLinks` (8) are kept; the selection comes from the link that
  heard one last (`CitpSession.SelectionAt`). Only the first link logs fully;
  keep the log rate-limited (Titan reconnects many times a second).
- **Desk keys, confirmed (Host 0.19):** `Core/Titan/DeskTypeQueue` (tested)
  holds each `POST /api/v1/desk/keys` request as one job; the answer waits for
  the window app (`DeskTyper`) to type it whole and report on
  `/local/desk/jobs/done` (it long-polls `/local/desk/jobs/wait`). Refused:
  over 2 s old when picked up, never picked up, Titan not the foreground
  window (`DeskKeys.IsTitanProcess`), or `SendInput` returning 0 (UIPI). Keep
  it all-or-nothing and never answer "typed" before the window says so.
- **Two devices on one desk (Host 0.21.1):** `Core/Titan/DeskSharing` (pure, used inside `DeskTypeQueue`'s lock, in typing
  order). Every line has its device (the paired token's id). `DeskKeysRequest.Selected` (optional) is what a level on its own
  is for; without it (older apps, the Pi) it's the device's own last selection, for 1 s when CITP is linked (its deck has
  then seen the change), always when not. Another device selected last: fixtures named in front. Changed on the desk itself
  within 1.5 s: refused, never the operator's selection taken. A line in pieces is kept for its device (`_unfinished`, 1 s,
  then `exit`). A refusal before the first key says `nothingTyped`: the app may send it again. About 16 keys go to the window
  at a time. Only for typing: the Titan keys and sACN ways in don't go through the queue.
- **Ways in to the desk (Host 0.21): two more routes for `/desk/keys`, NOT
  PROVEN ON A REAL TITAN 19.** Typing (above) stays the default and is
  unchanged. `DeskRouteState` only lets another be chosen once its self test
  has worked on that PC; a later miss puts it back to typing. `DeskLineRouter`
  picks the way before any key goes out: a line with a key the chosen way
  can't press is typed whole, and a long line's pieces (and its Exit) all go
  the way the first did. A line that fails is reported in the same shape as
  ever, **never sent again another way** (it could go in twice).
  - `titanKeys` (`TitanInputs`, `TitanActions.PressKeys`): `Menu/InjectInput`
    OnButtonDown / OnButtonUp. Ids are from macros Titan recorded.
    `KeypadThrough.0` is inferred (only "KeypadThrough" was seen). And, Not,
    "." and Backspace weren't found anywhere, so those lines are typed. Exit
    is `Menu/ExitRootOrLatched`. The WebAPI is its own user on Titan 19, so
    the keys may never reach the desk: the test keeps and puts back that
    user's selection. Never `InjectPanelInput` (macros record it), never Clear.
  - `sacnKeys` (`TriggerKeys`, `SacnKeyStream`, `SacnKeySender`): the Host's own
    sACN universe (default 63000, priority 100), one address per key, for
    Titan's Triggers window (System > Triggers, "Hardware" triggers, taught
    with Learn). 40 packets a second, 3 down and 3 up per key (150 ms a key),
    zeros to keep it alive, stream terminated 20 s after the last key.
    **Never renumber the addresses**: taught desks would press wrong keys. The
    universe is refused when it's in Titan's patch or something else sends it,
    checked again on every line. `DmxUniverses.Ignore` keeps our own packets
    out of the levels and the Slate Book. The packets go out on every adapter
    (TTL 1), so another Titan on the network with the same triggers in its
    show would press its keys too.
  - Self test (`DeskRouteService.Test`, Test mode only): sends "fixture Enter"
    for a fixture that isn't selected and watches `CitpService.Selection()`
    until 2 s after the last key. worked / missed / cantTell; with no CITP
    link nothing is sent. It only reads CITP. After a miss it sends Exit the
    same way. Lines from the deck are refused while it runs.
  - Paired: `GET desk/routes`, `POST desk/routes/test|choose`,
    `POST desk/triggers/universe|send|taught`; all answer `DeskRoutesDto`.
    Test and the triggers are refused in Show mode; a chosen way still works.
  - Checked only on Linux against throwaway stand-in sockets (not in the
    repo): the packets, calls, timing and test logic. Whether Titan takes
    either, whether 3 packets is long enough for its triggers, and what its
    Learn does with a universe this high are all unknown.
- **No Fake Titan.** It was removed in Host 0.11.0 (and `fake_titan.py` with
  it) now testing is on a real Titan: don't bring it back. The installer only
  deletes its old firewall rule.
- **Titan log** (`TitanLog`): the desk link, pass-through and CITP write to it.
  Poll paths (`TitanLog.IsPoll`) are counted, and only listed again when their
  status changes. Window: `/local/titanlog`; iPad: `/api/v1/titanlog?after=`.
  Calls TitanDeck sends straight to the real WebAPI on 4430 don't pass through
  the Host, so they aren't logged yet (a pass-through port is the plan).
- **Patch report** (`PatchReader`): the patch comes from files Titan writes
  (Disk > Reports > Fixtures, in every user's Documents\Titan\Reports), never
  from Titan's Patch menu. Report columns aren't documented, so `TitanPatch`
  finds the user-number and address columns by name. The dimmer channel comes
  from the fixture's .d4 (`<Mode><Include><Attribute ID="Dimmer"
  ChannelOffset="12,13">`, 1-based, coarse then fine; `Master_Dimmer` in
  multi-cell modes; colour channels when the dimmer is virtual), checked
  against real Avolites files. DMX line N is taken as sACN universe N.
  Paired: `GET /api/v1/patch`. "Ask Titan" (`Reports/GenerateReport` on the
  4430 user) is experimental and logged.
- **Slate Book** (`Core/Slate`, `SlateService`; paired `GET /api/v1/slate`
  (`?summary=true` for just the slate showing), `/slate/day/{day}`,
  `/slate/match/{day}/{id}`, POST `/slate/take|new|letter|set|note`): read
  only, from `DmxUniverses`; it never talks to Titan. TAKE / NEW SLATE / a
  letter log the whole look (base64 per universe) and what changed since the
  line before, named by `PatchFixture.Attributes` (every .d4 attribute with a
  channel) or by address. `LookWatcher` logs a change once the output has been
  still for 3 s, leaving out channels that changed in 3 of the last 6 samples
  (effects). Nothing is logged until the day's first TAKE/NEW SLATE; at most
  `SlateBook.MaxEntries` lines a day. One file per local day, written via a
  temp file; the slate showing carries over in `state.json`.
- **Slates as Titan cues (0.23, Test mode; `SlateCueRecipes`, `SlateCueRunner` in Core, `SlateCueService`,
  Data\SlateBook\cues.json):** `Playbacks/StoreCue?group=PlaybackWindow&index=N` with `Playbacks.RecordMode` =
  `RecordCueModeStage`, because the 4430 user's own programmer is empty. StoreCue records on whichever page is
  showing, so N is one past the highest index used on ANY page; Titan also refuses a button in use (Avolites
  forum). Never call `ReplacePlaybackCue`, never retry StoreCue, always put the record mode back. The legend is set
  with `Handles/SetSourceHandleFromHandle`, `Handles.PendingLegend`, `Handles/SetLegend`; the source handles are
  cleared first because SetLegend renames all of them. A cue is only fired when titanId AND legend still match.
  From api.avolites.com/19.2 and avosupport.de, not a desk. The older `/slate` calls are shared with the LX Cart:
  don't change their shapes.
- **Updates** (`HostUpdate`/`HostUpdater`): only releases tagged `host-v*` with a
  `TitanDeckHost-Setup-*.exe` asset under
  `https://github.com/thomasshepley/SLAPP/releases/download/host-v`, verified
  against the asset's `digest` (sha256) after download, and again by the window
  before it runs the installer with `/SILENT /UPDATE=1` (the installer reopens
  the window when it sees `/UPDATE=1`). Never loosen either check.
- Same house rules as the repo: regular hyphens, branch + PR, no secrets in git.

## Build, test

- Everything compiles on Linux/macOS too (`EnableWindowsTargeting`):
  `dotnet build TitanDeckHost.sln`, `dotnet test tests/Core.Tests`.
- The service runs on Linux for API smoke tests (Windows facts read as
  unknown): `dotnet build src/Service -p:RuntimeIdentifier= -p:SelfContained=false -o out`,
  then `dotnet out/TitanDeckHost.Service.dll`.
- CI: `.github/workflows/host.yml` tests on Ubuntu, builds the installer on
  Windows, and on `main` publishes the GitHub release `host-v<version>`.
