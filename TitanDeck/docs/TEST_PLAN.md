# TitanDeck test plan - home setup

Goal: every feature exercised once against a real Titan PC, on home Wi-Fi,
with the iPad and the on-screen (fake) Stream Deck. Tick things off as you go,
and note anything odd. The **Recent calls** list in Settings shows every
request to Titan with its result and time, which is the first place to look.

Things nobody has been able to check yet, because they need your PC, are
marked **(unconfirmed)**. If one doesn't work, that's useful, not a failure:
tell me what happened and I'll fix it.

## 1. PC (once)

- [ ] Titan running, with a show loaded and a few fixtures patched.
- [ ] Titan **User Settings → WebAPI** on.
- [ ] RDP enabled: RDP Wrapper installed, all green in RDPConf (see the build
      plan's "PC side" section). A Windows user **with a password**.
- [ ] Windows Firewall, **Private** profile: allow TCP **3389** (RDP) and TCP
      **4430** (Titan WebAPI). Set the home Wi-Fi to **Private** in Windows
      network settings, or the rules won't apply.
- [ ] Note the PC's IP: `ipconfig` → IPv4 Address, e.g. 192.168.1.20.
- [ ] Quick check from any browser on the same Wi-Fi:
      `http://<PC-IP>:4430/titan/get/System/SoftwareVersion` shows Titan's version.

## 2. Mac: build onto the iPad

TestFlight replaces this section: install TitanDeck from the TestFlight app and
skip to step 3. Use Xcode only for quick fix-and-retry loops.

```bash
cd ~/Developer/SLAPP
git checkout main && git pull
cd TitanDeck
FreeRDP/fetch.sh          # downloads the remote-desktop library (first time ~1 min)
xcodegen generate
open TitanDeck.xcodeproj
```

- [ ] Pick your **iPad** (plugged in, Developer Mode on) → **⌘R**.
- [ ] If you ran an earlier build, go to **Settings → Stream Deck → Reset to
      default profile** to get the new keypad layout.
- [ ] iPad: when asked, **Allow** "find devices on your local network". If you
      tap Don't Allow, the orange "Local Network off" warning appears, with a
      button to fix it.

## 3. Titan connection

- [ ] Settings → Titan PC address → **Test connection** → shows the Titan version.
- [ ] **Fire test playback 1** and **Release playback 1**: playback 1 goes on/off
      in Titan. Times in **Recent calls** (expect well under 100 ms on Wi-Fi).

## 4. Deck: keypad, intensity, menu

Use the **Deck** tab, or Settings → **Show virtual Stream Deck**
(15-key model). The virtual deck is drawn in landscape like the real hardware, so
with portrait mounting its labels are sideways. That's correct for a deck on
its side. The Deck tab shows the portrait layout upright.

The Deck tab shows **Titan's command line** live at the top, so you can see
each key land.

**Real Stream Deck:**
- [ ] Install **Elgato Stream Deck Connect** from the App Store.
- [ ] Open it and follow its steps to switch on the driver in iPad Settings.
- [ ] Plug the deck into the iPad's USB-C (or the hub) with TitanDeck open.
- [ ] Settings → Stream Deck shows its name. Pick how it's mounted under
      **Deck mounted**, so the labels read upright.
- [ ] If it stays dark, Settings says why (driver off, or a missing entitlement).

- [ ] Keypad digits and **@** appear on the command line, e.g. `1 @ 5`.
      **(unconfirmed: whether @ needs spaces around it)**
- [ ] **ENTER** runs the line (e.g. selects fixture 1 at 50%) and clears it.
      **(unconfirmed: Enter is "read the line, RunCommand, start a new one" -
      check it behaves like the console's Enter)**
- [ ] **CLEAR** with something typed: clears the line. Pressed again with an
      empty line: clears the programmer.
- [ ] **EXIT** leaves a Titan menu.
- [ ] **Menu**: hold it for **a second** and the main menu appears with one
      key per layout (Keypad, Quick Keys, Colour, Playbacks, Layouts). Tap one
      to open it.
- [ ] Intensity page: select some fixtures, then **+1 / +5 / +10 / -1 / -5 / -10**.
      **(unconfirmed: the API's units - if +5 jumps straight to full, it wants
      0-1 not percent; tell me and it's a one-line fix)**
- [ ] Playbacks page: GO / REL 1-6.
- [ ] A key pointed at something that fails flashes **red**.
- [ ] Settings → Stream Deck → **Deck mounted**: switch between the two
      portrait options and landscape; the virtual deck's images turn to match.
- [ ] **Light keys for live playbacks** (Settings): with Playbacks showing,
      fire playback 1 from Titan itself. GO 1 / REL 1 should get a white frame
      and bar. **(unconfirmed: whether Titan reports playback user numbers -
      Settings says "Working" or explains)**

## 5. Deck editor

- [ ] Settings → **Edit deck profile**: change a key's label, colour, icon and
      action; Save; it shows on the deck straight away.
- [ ] Add, duplicate, rename, move and delete a page. The main menu updates itself.
- [ ] **Export profile** (AirDrop it to the Mac or save to Files), then
      **Import profile** brings it back.

## 5b. Key styles (emoji, palette, pressed look)

- [ ] Settings > Deck profile > tap a key > Icon > Emoji: pick 🔥 and clear the
      label. The emoji fills the key on the preview and on the Stream Deck.
- [ ] Colour > Custom colour: pick an orange, tap +. It joins the swatches, and
      shows on another key's palette too. Long-press it > Remove from palette.
- [ ] When pressed: turn it on, red, label "LIVE". While held: the key turns
      red only while your finger is on it. Until pressed again: one press
      turns it red, the next turns it back. While the playback is live (Go key):
      red while the cue runs on Titan.
- [ ] A key with no pressed look turns the held colour (amber to start with,
      Settings > Deck > Held key colour) for as long as it's held (0.17).
- [ ] Hold the flash key when Titan can't answer: it flashes red, then goes back
      to the held colour until you let go.

## 5b2. Loading screen and patch report (0.18)

- [ ] Open TitanDeck: the loading screen checks Titan, the Stream Deck, remote
      desktop, the Host, sACN and the desk link; each row ticks or explains.
      Continue appears when they're done. The deck shows the TitanDeck logo
      with a shine moving across it; its keys do nothing until Continue.
- [ ] Turn the iPad round with rotation lock off: TitanDeck stays landscape.
- [ ] Leave the iPad alone longer than its auto-lock time: it stays on.
- [ ] Host 0.6 with a real patch report: Settings >
      Desk link > Use Titan's patch report on. Select a fixture: the flash key
      shows its level straight away, no nudge first. Settings shows "from the
      patch report".
- [ ] Bottom middle: keypad <-> Quick Keys (and back from CCT). Bottom right:
      Quick Keys <-> CCT. Nothing selected: the keypad's Menu key reads
      Nothing Selected, a tap does nothing, a hold opens the menu.

## 5b3. Test and Show modes (0.19, Host 0.7)

- [ ] Settings > Mode > Show: the confirmation says "All test features will
      be disabled if you confirm this". After it: no Test section, no Show
      virtual Stream Deck, no Recent calls or soak log, no Find addresses with
      Patch; no TEST badge on the Remote screen.
- [ ] Back to Test: all of those return and the TEST badge is back.
- [ ] Host window > Mode > Show (same confirmation): Ask Titan goes; the CITP
      card stays (and keeps following, Host 0.11+); badge says SHOW. Restart
      the PC: still Show.
- [ ] iPad in Show, Host in Test: the loading screen warns about the Host.

## 5c. Deck pages (0.13)

- [ ] Every page: keys with nothing on them are black on the Stream Deck, not
      left over from the page before.
- [ ] Menu key (0.17): on the keypad it reads Quick Keys and a tap goes to
      Quick Keys; there, Return to Keypad (bottom right) taps back. On any
      other page it shows the page's name and a tap goes to the keypad. Hold
      it (or Return to Keypad) for a second: the menu of all pages.
- [ ] Keypad: 1 0 2 Enter. The deck shows Quick Keys: the nudges, the flash key
      (middle column 3rd row), CCT (middle column 4th row) and Return to Keypad
      bottom right. 1 @ 5 Enter does NOT switch.
- [ ] Return to Keypad, type something, then tap Menu: back on Quick Keys.
- [ ] Hold Menu, pick Quick Keys: the same keys, flash and CCT included.
- [ ] Quick Keys > CCT > INTENSITY (bottom middle): straight back to Quick
      Keys.
- [ ] Remote screen, top left: "Currently Selected: 102" after 1 0 2 Enter, and
      101 after 1 0 1 @ 5 0 Enter. Is 101 really still selected on Titan?
- [ ] Clear on the selection page: back to the keypad, Currently Selected gone,
      and Titan's programmer empty. With digits typed, the first Clear only
      empties the line.
- [ ] CLEAR and ENTER each fit on one line.
- [ ] In Titan, record global colour palettes named 2700K, 3200K, 5600K. On the
      deck, select a fixture, CCT, 3200K: the fixture goes to 3200. A preset
      with no palette flashes red (the log says which palette is missing).
- [ ] Layouts page: keys show your workspace names; each brings its workspace
      up on the Titan screen. Does the remote desktop follow?
- [ ] Select on the desk, then nudge intensity on the deck: does it act on the
      desk's selection? (The API may have its own programmer - note what happens.)
- [ ] Numbers on the keypad are big and readable from arm's length.

## 5d. Playbacks page and flash (0.14)

- [ ] Playbacks page: three GO keys reading GO 1 / GO 2 / GO 3, Fade In and
      Fade Out rows under them, Connect Cue below.
- [ ] Connect Cue: the GOs go red (PICK). Tap one: the deck lists Titan pages
      that have playbacks, then the cues on the page you pick, live ones green.
      Pick one: the GO shows its legend. With more pages than keys, MORE pages on.
- [ ] Connect Cue again: Unassign under a filled GO empties it. Done goes back.
- [ ] GO fires the cue (the key lights while it's live). A GO or fade key with
      nothing on it just flashes red. DONE fits on one line.
- [ ] Fade In: the picker offers 0, 0.1, 0.2, 0.25, 0.3, 0.5, 1, 3 and 5 s. Pick 5s. Open the cue in Titan: is its fade in now 5 s? Same for
      Fade Out. **Experimental:** if Titan's time doesn't change, note what the
      log says (the request body format isn't documented).
- [ ] Settings > Deck > Flash fades: add 1-99, 5 s.
- [ ] 1 0 2 Enter, hold HOLD FOR 0%: the fixture snaps to 0 and comes back on
      release.
- [ ] (0.51.1) 101 at 30%, 102 at 80%, both selected: hold HOLD FOR 0% and let
      go. Each comes back to its own level, and both are still selected.
- [ ] (0.51.1) Hold HOLD FOR 0%, change page while holding, let go: the lights
      come back. The same with CLEAR, and with another fixture selected.
- [ ] (0.51.1) 1 0 1 @ 8 0 Enter, then +10 at once: 90%.
- [ ] (0.51.1) 101 at 30%, 102 at 80%, both selected, +10: 40% and 90%, and
      both are still selected.
- [ ] (0.51.1) Two devices: select 101 on one and 102 on the other straight
      after, then a level on each at once. Each light gets its own.
- [ ] (0.51.1) 1 0 1 @ 5 0 Enter, then CLEAR at once: 50%, nothing selected.
- [ ] 4 5 Enter, hold: it fades down over 5 s, release fades it back over 5 s.
      Does it come back to where it was, or does release drop it to the
      playbacks' level? (Release is Titan's "release programmer", so a level
      set in the programmer before the flash is lost - note it.)
- [ ] Flash with a fixture selected on the desk (not on the deck): what happens?

## 5e. Desk link and live intensity (0.16, needs Host 0.4)

Before you start: on the Titan PC, back up Titan's .exe.config yourself too.

- [ ] TitanDeck Host > Desk selection for TitanDeck says Off. Turn on. Restart
      Titan. It says On. (Note which .exe.config it changed - tell Claude.)
- [ ] On the PC: `netstat -an | findstr 4433`. Is it 127.0.0.1 or 0.0.0.0?
- [ ] TitanDeck Settings > Desk link: Status says Linked.
- [ ] Select a fixture in a Layout on the desk: within a second the deck
      shows the intensity keys and the Remote screen says Currently Selected.
      Select 10 fixtures: it says "101-110". Clear on the desk: keys go away.
- [ ] Same from the Fixtures window, and from the desk keypad (101 Enter).
- [ ] Does Titan's UI feel any slower with the desk link on? (It polls
      about 3 times a second.)
- [ ] Linked: deck +5% changes the fixture you selected on the desk, and
      the desk's programmer shows it. Clear on the desk clears it.
- [ ] Deck keypad while linked: does 101 @ 50 show on the desk's command line?
- [ ] Live intensity: with the fixture selected, nudge +5% once. The flash
      key changes to its level (e.g. "55%") and follows a fader or cue live.
- [ ] Hold HOLD FOR 0% (no fade rule): fixture goes out, comes back exactly.
- [ ] Settings > Desk link > Find addresses with Patch ON: select a new
      fixture. Does Titan's Patch window open or stop the programmer
      anywhere (desk or deck)? Turn it off again if it does.
- [ ] Unplug the PC's network for 5 s: Status says not answering, the deck
      still works (on its own WebAPI user), and it re-links when plugged back.

## 5e2. Titan 19 calls and the Titan log (TitanDeck 0.21, Host 0.9)

- [ ] TitanDeck Host's checklist: "Titan 19 WebAPI calls" says Problem.
      Turn on (on the PC). It says what it restarted; if it says restart
      Titan, do that.
- [ ] TitanDeck Settings > Connection: turn on Through TitanDeck Host.
      Test connection still shows Titan's version.
- [ ] Keypad 1 @ 5 0 Enter, Clear, Exit, a fade time, the Layouts page:
      each works, and each call shows in the Host's Titan log
      ("TitanDeck - WebAPI"). Anything red: Copy the log and send it over.
- [ ] Playbacks page: GO fires the cue (key lights), GO again releases it.
- [ ] Magic Keyboard on the remote desktop: type in a Titan legend box or
      Notepad. Arrows, Backspace held (repeats), Esc, F-keys, Shift-click,
      Cmd-C / Cmd-V (as Ctrl-C / Ctrl-V). Switch Settings > Remote desktop >
      Keyboard's Command key to Windows key: Cmd opens the Start menu.
      Swipe home mid-keypress: nothing stays held on the PC.
- [ ] Keypad types on the desk (0.22, Host 0.10, Host window open on the PC):
      Settings > Desk link > Keypad types on the desk is on. Type 1 0 1
      Enter on the deck: the desk's command line shows it and fixture 101 is
      selected on the desk. @ 5 0 Enter: it goes to 50% on the desk. +10%
      on the deck moves it too. Clear, Exit. Each key shows in the Host's
      Titan log as Desk keys. Close the Host window (tray > Close): the
      keypad still works over the remote desktop if that's connected.
- [ ] Selection at a glance (0.23): select several fixtures. The Remote
      screen's top bar shows their numbers then "+N more"; tap it for all of
      them. The chevron on the right folds the Menu / keyboard / connection
      controls away and back (green dot = OK). On the deck, Quick Keys' row
      above Clear shows the numbers; tap it for the next ones. The keypad's
      Menu key shows e.g. "901 +18".
- [ ] Intensity on the desk (0.23, keypad types on the desk, live level known
      - nudge once if the flash key doesn't show a %): +10% / -10% move the
      fixture by 10% on the desk's own programmer; Hold for 0% takes it out
      and puts it back.
- [ ] On-screen keyboard (0.22): the keyboard button (top right) shows the
      iPad keyboard with Esc / Tab / Ctrl / Alt / arrows / Del above it. Type
      in a Titan legend box: letters, capitals, numbers, £ @ " #, Backspace,
      Return. Ctrl then A selects all. Tapping the desktop doesn't hide it;
      the button or the keyboard's hide key does.
- [ ] No Windows password: TitanDeck Host > Accounts with no password >
      Allow (on the PC). Leave the password blank in TitanDeck's Remote
      desktop settings and Connect: Titan's screen appears.

## 5f. Desk selection over CITP (Titan 19: TitanDeck 0.21, Host 0.9; full feature from Host 0.11)

Titan 19's WebAPI can't see the desk's selection, so this goes the way
Capture does. **Use a copy of your show** (Disk > Save As first), and save
the CITP lines from the Titan log (Copy) for Claude whatever happens.

- [ ] TitanDeck Host (Test or Show mode): the **Follow selection via CITP**
      card is there and says Off. Switch on (read the warning).
- [ ] The card says "Waiting for Titan to connect". Does Titan appear in its
      list (LightingConsole "Titan" ..., on this PC)? Note the TCP port.
- [ ] In Titan, look for TitanDeck Host as a visualiser (probably Patch >
      Active Fixtures, or the CITP / visualiser connections). Connect it the
      way you'd connect Capture. Note exactly what Titan shows and asks.
      **Say no to anything that offers to send or sync the patch.**
- [ ] The card says Linked with Titan, and how many fixtures it knows.
      Does that match the show?
- [ ] Select a fixture in a Layout: does the card's "Selected" show its
      number? Select 10, clear, select from the keypad - same each time?
- [ ] With TitanDeck's desk link on: the deck shows the intensity keys,
      Settings > Desk link says Linked over CITP, and +5% moves the fixture
      you selected on the desk.
- [ ] Afterwards, check the patch didn't change at all (same addresses,
      no new or missing fixtures). If anything changed, tell Claude straight away.
- [ ] Switch the Host to Show (Host 0.11+): the card stays, CITP stays linked
      and the deck still follows the desk's selection.

## 5f2. Ways in to the desk (TitanDeck 0.47, Host 0.21)

Neither new way has been tried on a real Titan. **Use a copy of your show.**
Test mode, CITP linked (5f), Titan in front, nothing half typed on the desk.

- [ ] Settings > Desk > Ways in to the desk: Typing is "In use".
- [ ] **Find the best way in** > Test. The desk selects a fixture for Typing
      and it says "Worked in ... ms". What does it say for Titan's own keys?
      Did anything at all happen on the desk?
- [ ] **Teach Titan the keys**: do the steps match what Titan shows? Does Send
      fill in the universe and address (63000 and the key's)? Note what's
      different. Teach 0 to 9 and Enter, then @, Thro, And and Exit.
- [ ] Test again: what does it say for sACN keys, and how fast?
- [ ] Use This One on a way that worked, then with another window in front of
      Titan: 1 THRU 5 Enter, @ 50 Enter, a Groups key. All right on the desk,
      no key missed or doubled? Press several Quick Keys quickly.
- [ ] Copy the Titan log for Claude, whatever happened.
- [ ] Afterwards: Use This One on Typing if anything was wrong.

## 5g. Slate Book (TitanDeck 0.27, Host 0.13)

Logs the look on stage per slate and take, from Titan's sACN. Read only: it
never talks to Titan. Needs the Host paired and Titan's sACN reaching the PC.

- [ ] Deck: hold Menu for the main menu: the last key is **SLATES**. It opens
      the Slate page: SL / TK showing the slate and take, DAY/NIGHT, NEW SLATE,
      TAKE +, FX, LETTER, and Return to Keypad where Menu is.
- [ ] Set the lights, press **NEW SLATE**: SL goes up one, TK reads 1. The
      Slates tab shows the slate with take 1 and the time.
- [ ] Change a fixture's level on the desk and leave it: a few seconds later a
      change appears under that take ("101 Dimmer 60 → 45%"). With a patch from
      CITP or a report, changes are named by fixture and attribute; without,
      by address (U1.37).
- [ ] Run an effect (a chase): nothing is logged while it runs on its own.
- [ ] **TAKE +**: TK goes up, a new take in the tab. **LETTER**: 112 → 112A,
      take 1 (no I or O). DAY/NIGHT and FX toggle on the deck and in the tab.
- [ ] Slates tab: hold New Slate → Type a Slate... → 140 → Log. Put Right
      (pencil) changes the slate or take without logging.
- [ ] Swipe a line → **Match**: with nothing changed, "It matches". Change a
      fixture, Again: it's listed, biggest difference first.
- [ ] Swipe → **Note**: the note shows under the line, and after a refresh.
- [ ] Restart the PC: the slate showing and today's book are still there. The
      calendar menu shows earlier days.
- [ ] Unplug the network (no sACN): NEW SLATE flashes red and the tab says why.

### Slates as Titan cues (TitanDeck 0.55, Host 0.23, Test mode)

Never tried on a real Titan. Use a **copy of a show**, away from a show. The
Titan log says what Titan answered to each step.

- [ ] Put the desk in Record By Fixture, with cues on two or more pages of the
      Playbacks window. Show a page other than the first. Light something, NEW
      SLATE, then **SAVE CUE**. The Slates tab gives its name and place.
- [ ] On the desk: one new button there, named "SL ... TK1 ...". Every other
      cue is where it was, with its own name. The record mode is unchanged.
- [ ] Do the same with levels only in the desk's programmer, then only from a
      playback: both are in the cue.
- [ ] Change the lights and press SAVE CUE within 3 seconds: refused.
- [ ] Clear, release everything, then **RECALL** and press the slate once:
      nothing changes on stage. Press again: the look is back, and the Slates
      tab says it matches. Note the fade it uses.
- [ ] Save a second, different slate. Recall one then the other: the first is
      released, with no blackout in between. One of your own playbacks left
      running stays running, and the tab lists what's different.
- [ ] With lights held in the desk's programmer, recall: the tab says what
      doesn't match.
- [ ] Rename a saved cue on the desk, delete another: neither can be recalled.
- [ ] Load a different show: the saved slates say they aren't in it.
- [ ] Pull a grand master or group master down and save: does the cue hold the
      reduced levels?
- [ ] Host in Show mode: saving and recalling refused, Release still works.


- [ ] Settings → Remote desktop: PC address (blank uses the Titan address),
      Windows user and password, then **Connect**.
- [ ] Titan's screen fills the iPad. The connection pill (top right) shows
      Titan ms · RDP Live · Wi-Fi.
- [ ] Touch: tap = click; press and drag a Titan fader; two-finger tap = right
      click; two-finger drag = scroll; three-finger long press = Settings.
- [ ] Pull the PC's network for ~20 s, then put it back: a dimmed "Reconnecting"
      banner appears, then it comes back by itself.
- [ ] **Menu** (top right, next to the status pill) → Deck / Settings takes you
      out of the desktop; the Remote tab brings it back still connected.
      Menu → Disconnect ends it.
- [ ] Close and reopen TitanDeck: it does **not** connect by itself (unless
      Settings → "Connect when TitanDeck opens" is on).
- [ ] Tap the **Wi-Fi / Ethernet** part of the status pill: the connection panel
      shows the iPad's address, whether Titan and the PC are on the same network,
      and reply times. On Wi-Fi, **Allow Location** to see the network name and
      access point (iOS's rule). Signal strength isn't available to apps.
- [ ] Bonus security check: after one good connection, a different PC (or a
      reinstalled one) at that address is refused with a certificate message.
      Settings → **Forget saved PC certificates** clears it.

## 6a. Keypad Log (Remote screen)

- [ ] Connect the remote desktop, Stream Deck on the Keypad page. The black band
      says KEYPAD LOG. Type 102@30: it appears bottom left, no blinking cursor.
- [ ] Enter: the line goes green, then slides to the right. Do 3 more: only the
      last 3 stay, newest on the right and biggest.
- [ ] Clear or Exit throws away the line being typed.
- [ ] Switch the deck to another page: the Keypad Log goes once nothing's typed.
- [ ] Unplug the Titan network and type: the line turns red.
- [ ] Tap the status pill top right: it opens network details and never
      shrinks to dots.

## 6b. Companion

- [ ] **Companion** tab: the sidebar (iPad) lists Fixtures and the tools.
- [ ] Fixtures: a list of manufacturers, A-Z. Tap one to open its fixtures.
      Drag down the letter strip on the right: a big letter follows your
      finger and the list jumps. Searching opens every matching maker.
- [ ] Fixtures: search "skypanel", filter by type or maker, open one: specs,
      DMX modes chart (switch modes), the distance slider and falloff chart.
      **Compare** with another fixture.
- [ ] DMX modes: open an Astera Titan Tube. The picker reads "Mode 89 · D CCT
      GM CRO RGB" style titles, the yellow badge shows the number, and
      **Every mode** lists all 165 with their footprints. Tap Mode 195: the
      chart shows all 16 cells (Cell 16 at the end).
- [ ] SkyPanel S360-C: Mode 25 shows LE1 to LE12 then Fan at 193. A Kino Flo
      Celeb reads "P1 · ..." and an ARRI mode shows ARRI's description under
      its name.
- [ ] Pixel maps: open a Creamsource Vortex8 and pick an 8-zone mode. The panel
      appears with its zones coloured and numbered. Tap zone 3: its channels
      are listed and the DMX chart below dims everything else. Switch to a
      4-zone mode: the zones regroup. Try a Titan Tube 16-pixel mode and a MAC
      Aura PXL (Beam / Aura switch).
- [ ] From a fixture, **Open in** Beam / Stops / Power pre-fills that tool.
- [ ] Beam & Photometry, Stops (move the DMX slider, watch the curve chart),
      Power & Cable (add fixtures, change distro, temperature): numbers look sane.
- [ ] Colour & Gels: Enter RGB, move the sliders or type numbers: HSI updates
      live. Switch to Enter HSI: same colour, now set by hue/sat/intensity.
      Hex in and out. Green / magenta: a + Duv says "looks green, use Minus Green".
- [ ] Flicker: pick an HMI, set 24 fps 180°: "Will flicker", and the fix says
      172.8°. Tap 172.8°: "No flicker". Pick an LED, dim it to 10% at 240 fps.
- [ ] Sun: tap the map to move the pin; search a place; the location button.
      Scrub the time slider: the sun line on the map swings round. Sunrise /
      Golden / Noon / Sunset buttons jump the slider.
- [ ] Gels: the swatch book scrolls smoothly with all ranges. Search "201",
      filter Roscolux, filter CTO. Tap a colour: transmission, stops, "Looks
      like" from other ranges. The colour converter shows the nearest gels.
- [ ] FX Library: add a video and a picture from Photos, and one from Files.
      Each gets a thumbnail, size/fps/length and a guessed category. Open one:
      it plays; rename it, change the category. Select two, Send: the Send to
      PC sheet opens with both queued.
- [ ] Flicker: pick an ETC Source Four LED Series 2: refresh setting choices
      appear. Pick an ARRI SkyPanel: the note says high speed mode.
- [ ] Units & Mains: switch to imperial; distances show in ft and lux in fc.
- [ ] iPhone: no Remote tab and it opens on Companion. Settings → Remote desktop
      → "Show the Remote tab" brings it back.

## 6c. Send files to the PC

- [ ] On the PC: share a folder (e.g. Desktop\TitanDeck Drop) with your Windows
      user, Read/Write. Private network: file sharing on.
- [ ] iPad Files app → ⋯ → Connect to Server → `smb://<PC-IP>` → sign in.
- [ ] TitanDeck: Settings → File drop → Send Files to PC → Setup → Choose
      Folder → pick that share.
- [ ] The PC icon pulses when it's reachable. Add a few photos and a file,
      tap the PC: the ring fills, each file ticks, and they appear on the PC.
      Sending the same file again saves "name (2)".
- [ ] From Photos (or Files, Mail): Share → TitanDeck: the Send sheet opens
      with that file queued.
- [ ] iPad: drag a file from Files (Split View) onto the Send sheet.
- [ ] Turn the PC's network off: the status says "PC not reachable" and a send
      fails with a clear message, then works again once it's back.

## 6d. TitanDeck Host

- [ ] Download `TitanDeckHost-Setup-<version>.exe` from the newest `host-v`
      release on GitHub, copy it to the PC and run it (SmartScreen: More info >
      Run anyway). The Host window opens.
- [ ] Every check is green, or has a Fix button that turns it green.
- [ ] Host window: Show a pairing code. TitanDeck: Settings > TitanDeck Host >
      Pair. The PC shows up by name; tap it, type the code, Pair.
- [ ] A wrong code says so; 5 wrong codes kill that code.
- [ ] Settings > TitanDeck Host > the PC: the same checks as the PC window.
      Stop "Remote Desktop Services" on the PC, then Start it from the iPad.
- [ ] Send Newest rdpwrap.ini (with the iPad online): it says it applied, or
      that the newest ini doesn't cover the PC's build yet.
- [ ] Send to PC: the subtitle says TitanDeck Host. Files land in
      Public Documents\TitanDeck\To PC.
- [ ] Put a file in To iPad on the PC: it appears under From PC on the Send
      sheet. Get it, preview it, share it. On the PC it moves to To iPad\Sent.
- [ ] Stop the Host service: the sheet falls back to the shared folder (if set
      up), and Settings shows the Host as not answering.
- [ ] Remove the iPad in the Host window: TitanDeck notices and asks to pair again.

## 6d+. Picture quality (needs Host 0.2)

- [ ] Install TitanDeck Host 0.2 over 0.1. Its window has a Remote desktop
      picture card; press Weak signal, then Best.
- [ ] TitanDeck: Settings > Remote desktop > Picture quality. Pick each preset
      and Apply: a live session reconnects. "On the PC" says the PC matches.
- [ ] Remote screen > Menu > Picture > Weak signal: it reconnects; the desktop
      is plainer and softer but snappy on a poor link. Best: sharp, smooth.
- [ ] Without the Host paired, presets still change the iPad's half and say so.
- [ ] Windows Home without RDP Wrapper: the Host checklist offers Download &
      install (online), or TitanDeck > PC health > Send RDP Wrapper (offline),
      then Install on the PC.

## 6e. Wi-Fi (UniFi)

- [ ] In UniFi: Settings > Admins & Users > Create New Admin, Restrict to Local
      Access Only, role View Only (Site Admin if you want RF scans).
- [ ] TitanDeck: Wi-Fi tab > Set Up UniFi: the console's IP, that username and
      password. Connect: it says Connected (no internet needed).
- [ ] The header counts your APs and Wi-Fi clients. "This iPad" shows the AP
      you're on, its channel and your signal - walk away from it and watch.
- [ ] Channels: each band shows our APs as blue blocks and neighbours in grey.
      Quietest channels lists a few, with DFS marked on 5 GHz.
- [ ] Each AP shows channel, width, utilisation and clients per radio.
- [ ] Show Scan on an AP that's been scanned in UniFi: the per-channel chart.
- [ ] **Not during a show:** RF Scan on a spare AP. It warns first, its clients
      drop for a few minutes, then the chart appears.
- [ ] Wrong password: a clear message. Change the console's certificate (or
      point at a different console at the same address): refused until you
      Forget the Console's Certificate.

## 6f. grandMA consoles (0.48, all of it **(unconfirmed)**)

Use onPC, or a console away from a show, with a spare show loaded.

- [ ] Settings > grandMA console: follow the steps, connect, and the Console tab says Connected.
- [ ] Keys: `Fixture 1 At 50 Please` types on the console's command line and works. Oops, Esc and Clear too.
- [ ] Store, then tap a free group in Pools: it's stored. Tap it again with nothing typed: it's selected.
- [ ] MA key held with another key does the MA version.
- [ ] Playbacks: Go+, a fader, and Flash held then let go.
- [ ] Hold a Flash, turn the iPad's Wi-Fi off: the grandMA3 lets go within about 12 seconds.
- [ ] Encoders: change bank and page, turn one, turn one with Fine on.
- [ ] Load another show on the console: the app comes back by itself.
- [ ] grandMA2 only: hold a Flash from the app and change page on the console itself. Does it stick on?
- [ ] Showfile Starter, on a copy of your template: a small rig first. Read the log at the end and note every
      line that says Problem.
- [ ] The same rig as a plugin from a USB stick.
- [ ] Read the Console's Show (Shows menu in the Showfile Starter), with one of your own shows open: does it finish,
      and do the Patch, Groups, Presets and Pages lists match the show? Note how long it took and whether the
      console stuttered while it read. Share as a File should offer a .json named after the show.
- [ ] Press Stop half way through a read, then Read It Again at once: it should start again and finish. Close the
      screen half way through another, then start a Showfile Starter build: the console shouldn't say the Show
      Reader is still running for more than a moment.
- [ ] Build with the Showfile Starter, then read the show, then go back to Build: the last build's result and log
      should still be there.
- [ ] Showfile Starter, Titan sheet (needs no console and no Host): choose what Titan runs on and read Will Titan
      output it? against what you know of that desk. Share as Text and Share as a File (a .txt named after the
      show). Look at it on an iPhone and an iPad.
- [ ] Follow the sheet on Titan for a small show (two kinds of light, one wired, one wireless) and note every step
      that is wrong, missing or called something else on the desk: softkey names, the DMX Settings steps, group
      masters on page 60 and their mode. The steps are from the manual and haven't been tried on a desk.
- [ ] Patch Check with TitanDeck Host paired: with nothing patched, patched as the sheet says, one fixture moved to
      another address, one renumbered and one extra. Does each list say what is true, and does the date fit the
      report? Also with no Host paired, and with a Host that has no patch yet.
- [ ] Showfile Starter, TV & Film with no fixtures: Build, then look in Menu, Output Configuration and Menu, DMX
      Protocols. Note which universe each DMX socket ended up on, and that there are three sACN lines (1-6, 7-10,
      11-17), switched off.
- [ ] The same with a few lights in each band: the executor page should have a fader for All, each kind of light,
      Wired and Wireless. Does each fader pull its group down, and does its key select the group?
- [ ] Masters together: All at 50 and one kind at 50. Do that kind's lights sit at about a quarter? Then run the
      Masters at Full macro: every master should go back up.
- [ ] Load another show, then load the built one again with Output Stations and DMX Protocols ticked in the Load
      Show options. Are the DMX sockets and the sACN lines as the build left them?

## 7. Soak log

- [ ] Settings → **Soak test log** lists the drop-out you caused in step 6,
      with its length.
- [ ] **Export log as CSV** opens in Numbers / Excel.

## 8. iPhone, Watch, Siri (if you have time)

- [ ] Run on an iPhone (pick it in Xcode). It opens on the **Deck** tab, with
      big keys upright and a wider layout sideways.
- [ ] Shortcuts app → new shortcut → TitanDeck → **Fire Titan Playback** →
      playback 1 → run. "Hey Siri, fire a playback in TitanDeck" also works.
- [ ] Apple Watch (paired to that iPhone): install TitanDeck from the Watch app.
      Turn the crown to pick a playback, then **hold GO**: the ring fills and it
      fires. The result shows "via iPhone" with a time. Double tap (Series 9 /
      Ultra 2) fires too.

## Report back

For anything that misbehaves: what you pressed, what happened, and the line
from **Recent calls** (or a screenshot). Unconfirmed items that turn out wrong
are usually a one-line change.
