// Draws the decks the service sends and sends presses back. It decides two
// things itself: whether a touch looks meant, and when it can't trust what
// it's showing. Everything else is in ../src.

const $ = (id) => document.getElementById(id);
const client = crypto.randomUUID();

const DWELL = 120;        // a key that reaches the desk needs this long, or a clean tap
const WANDER = 26;        // a touch that slides further than this (px) wasn't a press
const PALM = 170;         // a contact this big (px) isn't a fingertip
const TOO_MANY = 3;       // nor is this many at once
const SILENCE = 5000;     // the service says something every 2 s

let state = null;
let heardAt = performance.now();
let lostAt = null;

const post = async (what, body = {}) => {
  const answer = await fetch(`/api/${what}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body), signal: AbortSignal.timeout(what === 'pair' ? 12000 : 3000),
  });
  return answer.json();
};
const quietly = (what, body) => post(what, body).catch(() => null);

// --- Listening to the service ---

const events = new EventSource(`/api/events?client=${client}`);
const heard = () => { heardAt = performance.now(); if (!$('stopped').hidden) { $('stopped').hidden = true; tellCart(); } };
events.addEventListener('ping', heard);
events.addEventListener('settings', () => openSettings());
events.addEventListener('state', (event) => {
  state = JSON.parse(event.data);
  heard();
  draw();
});

setInterval(() => {
  if (performance.now() - heardAt > SILENCE && $('stopped').hidden) {
    $('stopped').hidden = false;
    dropTouches();
    tellCart();
  }
  if (lostAt) $('lost').querySelector('.since').textContent = `For ${clock(performance.now() - lostAt)}`;
}, 500);

const clock = (ms) => `${Math.floor(ms / 60000)}:${String(Math.floor(ms / 1000) % 60).padStart(2, '0')}`;

// --- Drawing ---

const SYMBOLS = {
  'play.fill': '<path d="M7 4l13 8-13 8z" fill="currentColor"/>', 'stop.fill': '<path d="M6 6h12v12H6z" fill="currentColor"/>',
  'pause.fill': '<path d="M8 5v14M16 5v14" stroke-width="4"/>', 'forward.end.fill': '<path d="M5 5l11 7-11 7z" fill="currentColor"/><path d="M19 5v14"/>',
  'arrow.right': '<path d="M4 12h16M14 6l6 6-6 6"/>', 'arrow.left': '<path d="M20 12H4M10 6l-6 6 6 6"/>',
  'chevron.left': '<path d="M15 4l-8 8 8 8"/>', 'chevron.right': '<path d="M9 4l8 8-8 8"/>',
  'arrow.uturn': '<path d="M9 6L4 11l5 5M4 11h10a5 5 0 010 10h-3"/>', 'arrow.turn': '<path d="M19 4v8a3 3 0 01-3 3H5M10 10l-5 5 5 5"/>',
  'lightbulb.slash': '<path d="M9 18h6M10 21h4M8 14a6 6 0 01-.8-6.700M10 4.600A6 6 0 0116 14M3 3l18 18"/>',
  lightbulb: '<path d="M9 18h6M10 21h4M9 15a6 6 0 116 0v1H9z"/>', sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2"/>',
  bolt: '<path d="M13 2L5 14h6l-1 8 8-12h-6z" fill="currentColor"/>', sparkles: '<path d="M10 4l2 6 6 2-6 2-2 6-2-6-6-2 6-2zM19 3v4M17 5h4"/>',
  film: '<path d="M3 5h18v14H3zM7 5v14M17 5v14M3 10h4M3 14h4M17 10h4M17 14h4"/>', slider: '<path d="M6 4v16M12 4v16M18 4v16M4 9h4M10 15h4M16 8h4"/>',
  'square.grid': '<path d="M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z" fill="currentColor"/>', 'square.stack': '<path d="M12 3l9 5-9 5-9-5zM3 12l9 5 9-5M3 16l9 5 9-5"/>',
  thermometer: '<path d="M10 14V5a2 2 0 114 0v9a4 4 0 11-4 0zM12 9v8"/>', link: '<path d="M10 14a4 4 0 006 0l3-3a4 4 0 00-6-6l-1 1M14 10a4 4 0 00-6 0l-3 3a4 4 0 006 6l1-1"/>',
};
/** The picture for an SF Symbol name, by its first words; none if there's nothing near. */
function picture(name) {
  const found = Object.keys(SYMBOLS).filter((k) => name === k || name?.startsWith(`${k}.`)).sort((a, b) => b.length - a.length)[0];
  return found ? `<svg viewBox="0 0 24 24" aria-hidden="true">${SYMBOLS[found]}</svg>` : '';
}

const luminance = (hex) => [0.299, 0.587, 0.114].reduce((sum, part, i) => sum + part * parseInt(hex.slice(1 + i * 2, 3 + i * 2), 16), 0) / 255;

function draw() {
  const { link, locked } = state;
  document.body.dataset.link = link.state;
  const shown = state.line || (state.selection ? `${state.selection}${state.level == null ? '' : `   ${state.level}%${state.mixed ? ' and others' : state.live ? '' : ' (typed)'}`}` : 'Nothing selected');
  const problem = link.state === 'down' ? null : state.problem;
  $('now').classList.toggle('problem', Boolean(problem));
  $('main').textContent = problem ?? shown;
  $('sub').textContent = state.newLayout && link.state === 'ok' ? `New keys from ${state.newLayout}: load them in settings`
    : state.line && state.selection ? `Selected: ${state.selection}` : link.text;
  $('lock').disabled = locked;
  $('open-settings').disabled = locked;

  $('alarm').hidden = !state.alarm;
  $('alarm').querySelector('span').textContent = state.alarm ?? '';

  const lost = link.state === 'down';
  lostAt = lost ? lostAt ?? performance.now() : null;
  $('lost').hidden = !lost;
  $('lost').querySelector('p').textContent = `${link.text}. Keys are off until it's back.`;

  $('locked').hidden = !locked;
  if (locked) $('settings').hidden = true;
  $('locked-why').textContent = link.state === 'unpaired' ? `${link.text}. Unlock to set it up.` : 'Locked: keys do nothing';
  if (locked) dropTouches();

  drawDecks();
  countViews();
  if (!$('settings').hidden) drawSettings();
  if (!locked && link.state === 'unpaired' && $('settings').hidden) openSettings();
  tellCart();
}

function drawDecks() {
  const decks = $('decks');
  while (decks.children.length > state.views.length) decks.lastChild.remove();
  state.views.forEach((view, number) => {
    let deck = decks.children[number];
    const shape = `${view.columns}x${view.rows}`;
    if (!deck || deck.dataset.shape !== shape) {
      const fresh = document.createElement('div');
      fresh.className = 'deck';
      fresh.dataset.shape = shape;
      fresh.style.grid = `repeat(${view.rows}, minmax(0, 1fr)) / repeat(${view.columns}, minmax(0, 1fr))`;
      for (let i = 0; i < view.columns * view.rows; i++) {
        const button = document.createElement('div');
        button.className = 'key empty';
        button.dataset.view = number;
        button.dataset.index = i;
        fresh.append(button);
      }
      if (deck) deck.replaceWith(fresh); else decks.append(fresh);
      deck = fresh;
    }
    const byIndex = new Map(view.keys.map((k) => [k.index, k]));
    [...deck.children].forEach((button, index) => drawKey(button, byIndex.get(index)));
  });
  fit();
}

function drawKey(button, key) {
  button.key = key;
  const now = JSON.stringify(key ? { ...key, tag: null } : null);
  if (button.drawn === now) return;
  button.drawn = now;
  button.className = ['key', !key && 'empty', key?.active && 'active', key?.held && 'held', key?.result, key && luminance(key.colour) > 0.6 && 'dark'].filter(Boolean).join(' ');
  if (!key) { button.removeAttribute('style'); button.replaceChildren(); return; }
  button.dataset.colour = key.colour === '#000000' ? 'black' : '';
  if (key.colour !== '#000000') button.style.setProperty('--colour', key.colour);
  const text = document.createElement('span');
  text.textContent = key.label;
  if (key.emoji) {
    const emoji = document.createElement('span');
    emoji.className = 'emoji';
    emoji.textContent = key.emoji;
    button.replaceChildren(emoji, text);
  } else {
    button.innerHTML = picture(key.symbol);   // our own pictures only, never the layout's text
    button.append(text);
  }
  button.size = null;
}

/** Text as big as fits its key. */
function fit() {
  const first = document.querySelector('.key');
  if (!first) return;
  const { clientWidth: width, clientHeight: height } = first;
  for (const button of document.querySelectorAll('.key')) {
    if (!button.key || button.size === `${width}x${height}`) continue;
    button.size = `${width}x${height}`;
    const word = Math.max(...button.key.label.split(/\s/).map((w) => w.length), 1);
    let size = Math.min((width - 14) / (word * 0.72), height * 0.34, 44);
    do button.style.fontSize = `${size}px`; while (button.scrollHeight > button.clientHeight && (size *= 0.92) > 10);
  }
}

/** As many decks side by side as there's room for. */
let askedViews = null;
function countViews() {
  const { clientWidth: width, clientHeight: height } = $('decks');
  if (!state || !width || !height) return;
  const { columns, rows } = state.shape;
  const count = Math.max(1, Math.min(Math.floor(width / ((height / rows) * columns * 0.9)), state.pages, 8));
  if (count === askedViews && state.views.length === count) return;
  askedViews = count;
  quietly('views', { count });
}
new ResizeObserver(() => { countViews(); fit(); }).observe($('decks'));
setInterval(countViews, 1000);

// --- Touches ---

const touches = new Map();   // pointer id -> what it's doing

const decksElement = $('decks');
decksElement.addEventListener('pointerdown', (event) => {
  event.preventDefault();
  const button = event.target.closest('.key');
  const touch = { x: event.clientX, y: event.clientY, button, key: button?.key };
  touches.set(event.pointerId, touch);
  try { decksElement.setPointerCapture(event.pointerId); } catch { /* already gone */ }
  if (event.width > PALM || event.height > PALM || touches.size >= TOO_MANY) {
    // A palm or a sleeve. What's already being held on purpose stays held.
    for (const other of touches.values()) forgetTouch(other);
    return;
  }
  const { key } = touch;
  if (!key?.acts || state.locked || state.link.state === 'down' || !$('stopped').hidden) return;
  if (key.instant) return send(touch);
  button.classList.add('waiting');
  const wait = key.sure ? state.clearHold : DWELL;
  if (key.sure) {
    const bar = document.createElement('span');
    bar.className = 'filling';
    bar.style.setProperty('--for', `${wait}ms`);
    button.append(bar);
  }
  touch.timer = setTimeout(() => send(touch), wait);
});

decksElement.addEventListener('pointermove', (event) => {
  const touch = touches.get(event.pointerId);
  if (!touch?.timer) return;
  if (event.width > PALM || event.height > PALM || Math.hypot(event.clientX - touch.x, event.clientY - touch.y) > WANDER) forgetTouch(touch);
});

const lifted = (event) => {
  const touch = touches.get(event.pointerId);
  if (!touch) return;
  touches.delete(event.pointerId);
  if (touch.timer && event.type === 'pointerup' && !touch.key.sure && !touch.key.hold) send(touch);   // a quick clean tap
  forgetTouch(touch);
  letGo(touch);
};
decksElement.addEventListener('pointerup', lifted);
decksElement.addEventListener('pointercancel', lifted);
decksElement.addEventListener('lostpointercapture', lifted);
addEventListener('contextmenu', (event) => event.preventDefault());

/** Not a press after all (or already sent): stop waiting. */
function forgetTouch(touch) {
  clearTimeout(touch.timer);
  touch.timer = null;
  touch.button?.classList.remove('waiting');
  touch.button?.querySelector('.filling')?.remove();
}

function send(touch) {
  forgetTouch(touch);
  touch.id = crypto.randomUUID();
  touch.sent = quietly('press', { id: touch.id, client, view: Number(touch.button.dataset.view), tag: touch.key.tag, sure: touch.key.sure });
}

/** After the press, always: the service lets go by itself if this never gets there. */
function letGo(touch) {
  if (!touch.id) return;
  const { id, sent } = touch;
  touch.id = null;
  sent.then(async () => { if (!(await quietly('release', { id }))) await quietly('release', { id }); });
}

function dropTouches() {
  for (const touch of touches.values()) { forgetTouch(touch); letGo(touch); }
}

setInterval(() => {
  const ids = [...touches.values()].map((t) => t.id).filter(Boolean);
  if (ids.length) quietly('holding', { ids });
}, 500);

// --- The lock ---

const lock = (why) => { dropTouches(); if (state && !state.locked) quietly('lock', { why }); };
$('lock').addEventListener('click', () => lock('the LOCK button'));
document.addEventListener('visibilitychange', () => { if (document.hidden) lock('the screen was hidden'); });
addEventListener('pagehide', () => lock('the page closed'));
// Inside the cart's dashboard: out of sight is locked, whichever way it was hidden.
new IntersectionObserver(([seen]) => { if (seen.intersectionRatio < 0.5) lock('the keys were out of sight'); }, { threshold: [0, 0.5, 1] }).observe($('decks'));

const knob = $('knob'), track = $('track');
let slide = null;
knob.addEventListener('pointerdown', (event) => {
  if (slide || event.width > PALM || event.height > PALM) return;
  knob.setPointerCapture(event.pointerId);
  slide = { id: event.pointerId, from: event.clientX, at: 0, room: track.clientWidth - knob.offsetWidth - 8 };
});
knob.addEventListener('pointermove', (event) => {
  if (event.pointerId !== slide?.id) return;
  slide.at = Math.min(Math.max(event.clientX - slide.from, 0), slide.room);
  knob.style.transform = `translateX(${slide.at}px)`;
});
const slid = (event) => {
  if (event.pointerId !== slide?.id) return;
  if (event.type === 'pointerup' && slide.at > slide.room * 0.9) quietly('unlock');
  slide = null;
  knob.style.transform = '';
};
for (const end of ['pointerup', 'pointercancel', 'lostpointercapture']) knob.addEventListener(end, slid);

// --- The dashboard around this page ---

const CART = ['http://127.0.0.1', 'http://localhost'];
let told = '';
function tellCart() {
  if (window.parent === window || !state) return;
  const stopped = !$('stopped').hidden;
  const message = { type: 'titandeck', link: stopped ? 'down' : state.link.state, locked: stopped || state.locked,
    text: stopped ? 'The keys have stopped' : state.alarm ?? state.link.text };
  const now = JSON.stringify(message);
  if (now === told) return;
  told = now;
  for (const origin of CART) window.parent.postMessage(message, origin);
}
addEventListener('message', (event) => {
  if (event.source === window.parent && CART.includes(event.origin) && event.data?.type === 'titandeck-lock') lock('asked to by the dashboard');
});

// --- Settings ---

$('alarm').querySelector('button').addEventListener('click', () => quietly('dismiss'));
$('now').addEventListener('click', () => { if (state?.problem) quietly('dismiss'); });

function openSettings() {
  if (!state || state.locked) return;
  dropTouches();
  $('settings').hidden = false;
  if (!state.paired) $('address').focus();
  drawSettings();
}
$('open-settings').addEventListener('click', openSettings);
$('close-settings').addEventListener('click', () => { $('settings').hidden = true; });

function drawSettings() {
  const { paired, layout, settings } = state;
  const asks = state.link.state === 'unpaired';
  $('paired').hidden = !paired;
  $('paired-with').textContent = paired ? `${paired.name || 'Titan PC'} (${paired.address}): ${state.link.text}` : '';
  $('pair').hidden = !asks;
  $('close-settings').hidden = asks && !paired;
  $('layout').textContent = `${layout.name}${layout.from ? `, from ${layout.from}` : ', the ones TitanDeck comes with'}${state.newLayout ? `. New ones from ${state.newLayout}.` : ''}`;
  $('load-layout').hidden = !state.newLayout;
  $('lock-after').replaceChildren(...state.lockChoices.map((minutes) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = minutes === 60 ? '1 hour' : `${minutes} min`;
    button.className = minutes === settings.lockAfter ? 'chosen' : '';
    button.onclick = () => quietly('settings', { lockAfter: minutes });
    return button;
  }));
}

/** Tap twice: once to ask, once to mean it. */
let sureUntil = 0;
$('forget').addEventListener('click', () => {
  if (performance.now() < sureUntil) { sureUntil = 0; $('forget').textContent = 'Unpair'; quietly('forget'); return; }
  sureUntil = performance.now() + 3000;
  $('forget').textContent = 'Tap again to unpair';
  setTimeout(() => { $('forget').textContent = 'Unpair'; }, 3000);
});
$('load-layout').addEventListener('click', () => quietly('load-layout'));

// A number pad on the page: there's no keyboard on the cart's screen. One
// that's plugged in works too, for a PC's name.
let typingIn = $('address');
for (const field of [$('address'), $('code')]) field.addEventListener('focus', () => { typingIn = field; });
for (const label of ['1', '2', '3', '4', '5', '.', '6', '7', '8', '9', '0', 'DEL']) {
  const button = document.createElement('button');
  button.type = 'button';
  button.textContent = label;
  button.addEventListener('pointerdown', (event) => {
    event.preventDefault();   // the field keeps the focus
    if (label === 'DEL') typingIn.value = typingIn.value.slice(0, -1);
    else if (typingIn.maxLength < 0 || typingIn.value.length < typingIn.maxLength) typingIn.value += label;
  });
  $('pad').append(button);
}
$('pair').addEventListener('submit', async (event) => {
  event.preventDefault();
  $('pair-answer').textContent = 'Asking...';
  const answer = await post('pair', { address: $('address').value, code: $('code').value }).catch(() => ({ error: "The Pi's service didn't answer" }));
  $('pair-answer').textContent = answer.ok ? '' : answer.error;
  $('code').value = '';
  if (answer.ok) $('settings').hidden = true;
});
$('file').addEventListener('change', async () => {
  const [file] = $('file').files;
  if (!file) return;
  let answer;
  try { answer = await post('import', { profile: JSON.parse(await file.text()) }); } catch { answer = { error: "That file isn't a TitanDeck profile." }; }
  $('file-answer').textContent = answer.ok ? 'Loaded' : answer.error;
  $('file').value = '';
});
