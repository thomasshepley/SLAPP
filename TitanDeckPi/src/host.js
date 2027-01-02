// TitanDeck Host on the Titan PC: pairing, the desk's keypad, its selection
// and levels (Host/HostClient.swift). Shapes are in
// TitanDeckHost/src/Core/Api/Messages.cs.
import { request } from './http.js';
import { typingPatience } from './keys.js';

export const HOST_PORT = 4431;

export class HostError extends Error {
  constructor(message, { status = null, unsure = false } = {}) {
    super(message);
    this.status = status;
    /** It was sent and never answered: the Host may have done it. */
    this.unsure = unsure;
  }
}

/** "192.168.1.20" or "titan-pc.local", and a port if it has one. Null if it's neither. */
export function readAddress(text) {
  const match = /^([a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?)(?::(\d{1,5}))?$/i.exec(String(text ?? '').trim());
  if (!match || (match[2] && (Number(match[2]) < 1 || Number(match[2]) > 65535))) return null;
  return { name: match[1], port: match[2] ? Number(match[2]) : HOST_PORT };
}

export class Host {
  constructor() { this.set(null); }

  /** {address, token} from pairing, or null. */
  set(pairing) {
    this.at = pairing ? readAddress(pairing.address) : null;
    this.token = pairing?.token ?? null;
  }

  async call(path, { method = 'GET', body = null, timeout = 2000 } = {}) {
    if (!this.at) throw new HostError('Not paired with TitanDeck Host.');
    let answer;
    try {
      answer = await request(`http://${this.at.name}:${this.at.port}/api/v1/${path}`, {
        method, body, timeout, headers: this.token ? { Authorization: `Bearer ${this.token}` } : {},
      });
    } catch (error) {
      throw new HostError(error.code === 'ETIMEDOUT' ? "TitanDeck Host didn't answer in time." : "Can't reach TitanDeck Host on the Titan PC.", 
        { unsure: !['ECONNREFUSED', 'EHOSTUNREACH', 'ENETUNREACH', 'ENOTFOUND', 'EAI_AGAIN'].includes(error.code) });
    }
    let json = null;
    try { json = answer.body ? JSON.parse(answer.body) : null; } catch { /* not JSON: the status says enough */ }
    if (answer.status < 200 || answer.status > 299) {
      const said = json?.error ?? json?.message;
      throw new HostError(answer.status === 401 ? "The Titan PC doesn't know this Pi any more. Pair it again."
        : said ?? `TitanDeck Host answered with error ${answer.status}.`, { status: answer.status });
    }
    return json;
  }

  hello() { return this.call('hello', { timeout: 1000 }); }
  pair(code, deviceName) { return this.call('pair', { method: 'POST', body: { code, deviceName }, timeout: 5000 }); }
  /** Types a line, whole. Resolves once the Host says it was typed; throws why
   * not. `selected` is the fixtures a level on its own is for, so the Host can
   * keep it off what another device has just selected (0.21.1). */
  typeOnDesk(keys, selected = null) {
    return this.call('desk/keys', { method: 'POST', body: selected ? { keys, selected } : { keys }, timeout: typingPatience(keys.length) });
  }
  selection() { return this.call('citp/selection', { timeout: 1000 }); }
  clearSelection() { return this.call('actions/clear-selection', { method: 'POST', timeout: 4000 }); }
  cueFade(titanId, fadeOut, seconds) { return this.call('actions/cue-fade', { method: 'POST', body: { titanId, fadeOut, seconds }, timeout: 20000 }); }
  groupFixtures(titanId, number) { return this.call(`groups/${titanId}/fixtures${number == null ? '' : `?number=${number}`}`, { timeout: 12000 }); }
  levels(users) { return this.call(`levels?users=${users.slice(0, 400).join(',')}`, { timeout: 1500 }); }
  expectLevel(users, level) { return this.call('levels/expect', { method: 'POST', body: { fixtures: users.slice(0, 400), level } }); }
  /** The keys a TitanDeck sent for the cart, unless it's the lot we `have`. */
  sharedDeck(have) { return this.call(`deck/shared${have ? `?have=${encodeURIComponent(have)}` : ''}`, { timeout: 4000 }); }
}
