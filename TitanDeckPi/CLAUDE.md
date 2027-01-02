# TitanDeck for the cart - notes for Claude

A TitanDeck client in plain Node for a Raspberry Pi with a touchscreen. The
iPad app is the reference: when a key should behave some way, read the Swift.

```
TitanDeckPi/
├── server.js            HTTP on 127.0.0.1:4440, the page, its event stream, who may call it
├── src/engine.js        the live state and every key that reaches the desk (App/AppState.swift)
├── src/deck.js          which page each deck shows, labels, paging (Deck/DeckSessionController.swift)
├── src/pages.js         built pages (DeckFlow, DeckCues, DeckGroups)     src/profile.js  profile JSON, default, grid
├── src/keys.js          lines and levels as desk keys (DeskKeys)         src/typing.js   one line at a time, never late
├── src/level.js         each fixture's level, and whether to believe it  src/titan.js    WebAPI calls
├── src/echoes.js        our own selections coming back late over CITP
├── src/host.js          TitanDeck Host's API                             src/store.js    its files
├── public/              the page: draws, and decides if a touch was meant
└── install.sh, titandeck-pi.service
```

## Rules

- **The service holds all the state, the page only draws.** A page can reload or die with a key held, so anything that
  has to be undone is undone in `engine.js`, never in the page.
- **Nothing goes to the desk late.** A press is refused when the link's down and dropped after 1.5 s in the queue
  (`typing.js`). No retries, no second route after a time-out: it may have been typed. The one exception is putting
  HOLD FOR 0% back (`must`), which is retried for a minute, with the fixtures named if the selection has changed.
- **Everything for the desk takes its turn in `typing.js`**, CLEAR and several-line jobs included, or it overtakes a line.
- **Levels are per fixture.** Lights at different levels are nudged and put back one line per level, then reselected.
- **Locking is enforced in the service**, as is holding CLEAR for the programmers.
- **A press carries the tag of the key as it was drawn** (`Deck.tag`). If the key has changed since, nothing happens.
- **Listens on 127.0.0.1 only**, checks Host and Origin, and the Host's token never goes to the page.
- **No npm packages.** Node 20 is the oldest it runs on (Pi OS Trixie).
- The level is never guessed: with none known, a nudge or a flash is refused.
- Titan is reached through the Host's pass-through (4436, so it's in the Titan log). The heartbeat, never a press,
  switches to 4430 when the Host is gone.
- Colour keys set the WebAPI user's selection on every press: an iPad shares that user.
- Keys come from the iPad through the Host's `/api/v1/deck/shared` and are checked by `readProfile`. Labels are only
  ever put on the page as text.
- The repo is public: no addresses, pairings or show data. No Fake Titan either; the tests' stand-ins stay in
  `test/helpers.js` and only answer what a test needs.

**Not tried on real kit yet** (Jan 2027): Titan, a Pi, the Corsair's touch sizes (`PALM` in `public/app.js`).
