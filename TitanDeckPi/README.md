# TitanDeck for the cart

TitanDeck's deck keys on a touchscreen, run by a Raspberry Pi. It pairs with
TitanDeck Host like an iPad does and works Titan the same way: the keypad types
on the desk, Quick Keys nudge the selection, and the cue, colour, group, master
and layout keys do what they do on TitanDeck.

Not yet tried on a real Titan, Pi or cart. Test it on a desk that isn't
running a show first.

## Install

On a Raspberry Pi with Pi OS Trixie or newer (it needs Node.js 20, which the
installer fetches):

```
git clone https://github.com/thomasshepley/slapp.git
cd slapp/TitanDeckPi
sudo ./install.sh
```

The keys are then at `http://127.0.0.1:4440/` **on the Pi itself**. Nothing else
on the network can open them. Run the installer again after a `git pull` to
update; the pairing and keys stay.

To remove it: `sudo systemctl disable --now titandeck-pi`, then delete
`/opt/titandeck-pi`, `/etc/systemd/system/titandeck-pi.service` and
`/var/lib/private/titandeck-pi` (the pairing).

## Pair it

1. Slide to unlock. The pairing screen comes up by itself.
2. On the Titan PC, open TitanDeck Host and choose Pair a device.
3. Type the PC's address and the 6 digits on the cart.

The keypad needs TitanDeck Host 0.19 or later, with its window open on the PC.

## Your own keys

It starts with the keys TitanDeck ships with. For yours: on the iPad, Settings >
Deck keys > Send keys to the cart (TitanDeck 0.52 and TitanDeck Host 0.22). The first
lot loads by itself. After that the cart tells you new ones are there and waits
for a tap in its settings, so keys never change under your hand. You can also load a
profile file exported from TitanDeck.

## What's different from the iPad

A screen on a cart gets leaned on, so:

- **It's locked** until you slide to unlock, and locks itself when it hasn't been touched for 5 minutes (1, 5, 15
  or 60 in settings), when it's out of sight, and when it restarts.
- **Keys that reach the desk want a proper press**: a clean tap, or a finger that stays put for a moment. A palm, a
  swipe or three touches at once do nothing.
- **Clearing every programmer needs CLEAR held** for just over half a second, with the line and the selection already
  clear. On the iPad it's a tap.
- **HOLD FOR 0% always lets go.** If the page, the screen or your finger goes missing, the service puts the level back
  itself. Each light goes back to its own level,
  even if something else has been selected since. If it can't, a red bar says which fixtures.
- **No link, no keys.** When Titan stops answering, the keys go red, within about 6 seconds even if a cable's pulled, and nothing you press is
  saved up to arrive later. Amber means Titan answers but TitanDeck Host doesn't: cues work, the keypad and levels don't.

FX and the Slate page aren't here. The cart has its own slate and scene tracker.

## Inside another page

The cart's dashboard shows it in a frame, 760 x 720 down the side of the
Corsair Xeneon Edge. It fits as many decks side by side as there's room for.

- It tells the page around it how things are: `postMessage({type: 'titandeck', link: 'ok' | 'partial' | 'down' |
  'unpaired', locked, text})`. `GET /api/state` gives the same.
- Send it `{type: 'titandeck-lock'}` to lock it.
- `POST /api/pair` with `{"address": "...", "code": "123456"}` pairs it from a setup page on the Pi.
- Only pages from `http://127.0.0.1` and `http://localhost` may frame it.

## Changing it

`npm start` runs it, `npm test` tests it. There's nothing to install. See [CLAUDE.md](CLAUDE.md).
