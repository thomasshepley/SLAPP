// Titan's WebAPI, the calls the deck needs (Titan/TitanEndpoints.swift,
// TitanClient.swift, TitanHandles.swift). Checked against Avolites' 19.2 docs
// there; keep parameter names in step with the app's.
import { request } from './http.js';

export const VIA_HOST_PORT = 4436;   // through TitanDeck Host, so it's in the Titan log
export const DIRECT_PORT = 4430;     // Titan's own, when the Host isn't there

export const number = (n) => String(Number(Number(n).toFixed(3)));
const clamp01 = (n) => Math.min(Math.max(n, 0), 1);

/** /titan/script/2/<path> for an action sent as one call, or null. */
export function actionPath(action) {
  const script = (name, args = {}) => {
    const query = Object.entries(args).map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`).join('&');
    return name + (query ? `?${query}` : '');
  };
  switch (action.type) {
    case 'playbackGo': return script('Playbacks/FirePlaybackAtLevel', { handle_userNumber: action.userNumber, level_level: 1, alwaysRefire: false });
    case 'playbackRelease': return script('Playbacks/ReleasePlayback', { handle_userNumber: action.userNumber, fadeTime: 0, useMasterReleaseTime: true });
    case 'setFaderLevel': return script('Playbacks/SetPlaybackLevel', { srcHandle_userNumber: action.userNumber, level_level: number(clamp01(action.level)) });
    case 'fireHandle': return script('Playbacks/FirePlaybackAtLevel', { handle_titanId: action.titanId, level_level: 1, alwaysRefire: false });
    case 'releaseHandle': return script('Playbacks/ReleasePlayback', { handle_titanId: action.titanId, fadeTime: 0, useMasterReleaseTime: true });
    case 'runMacro': return script('Macros/Run', { macroId: action.id });
    case 'recallWorkspace': return script('Workspace/Apply', { handle_userNumber: action.userNumber });
    case 'toggleHighlight': return script('Programmer/Editor/Fixtures/ToggleHighlight');
    case 'nextFixture': return script('Selection/Context/Global/PatternNext');
    case 'previousFixture': return script('Selection/Context/Global/PatternPrevious');
    case 'allFixtures': return script('Selection/Context/Global/ClearPatternSelect');
    case 'raw': {
      const path = String(action.path ?? '').replace(/^\//, '');
      // Only ever a call under /titan/script/2/.
      return !path || /(^|\/)\.\.?(\/|$)|%2e|[\\\s#]/i.test(path.split('?')[0]) ? null : path.replace(/\s/g, '%20');
    }
    default: return null;
  }
}

// --- Reading Titan's answers, whatever case or shape they come in ---

const field = (object, name) => {
  const found = object && Object.keys(object).find((k) => k.toLowerCase() === name.toLowerCase());
  return found === undefined ? undefined : object[found];
};
const int = (value) => {
  const n = typeof value === 'string' && value.trim() ? Number(value) : typeof value === 'number' ? value : NaN;
  return Number.isFinite(n) ? Math.round(n) : null;
};
function userNumber(raw) {
  if (Array.isArray(raw)) return raw.length ? int(raw[0]) : null;
  if (raw && typeof raw === 'object') {
    for (const name of ['userNumbers', 'userNumber', 'number', 'value', 'hashCode']) {
      const found = userNumber(field(raw, name));
      if (found != null) return found;
    }
    return null;
  }
  return int(raw);
}
const asLevel = (value) => {
  const n = typeof value === 'number' ? value : typeof value === 'string' && value.trim() ? Number(value.replace('%', '')) : NaN;
  return Number.isFinite(n) && n >= 0 ? (n > 1 ? Math.min(n / 100, 1) : n) : null;
};

/** The handles in a /titan/handles answer, or null if it isn't one. */
export function parseHandles(text) {
  let list;
  try { list = JSON.parse(text); } catch { return null; }
  if (!Array.isArray(list)) return null;
  return list.filter((h) => h && typeof h === 'object').map((handle) => {
    const properties = (Array.isArray(field(handle, 'properties')) ? field(handle, 'properties') : [])
      .map((p) => [String(field(p, 'key') ?? ''), field(p, 'value')]);
    const location = field(handle, 'handleLocation') ?? {};
    const isLevel = (k) => /level/i.test(k) && !/match/i.test(k);
    const levels = [...Object.entries(handle), ...properties].filter(([k]) => isLevel(k)).map(([, v]) => asLevel(v));
    const active = field(handle, 'active');
    return {
      titanId: int(field(handle, 'titanId')),
      userNumber: userNumber(field(handle, 'userNumber')) ?? userNumber(properties.find(([k]) => k.toLowerCase() === 'usernumber')?.[1]),
      active: active === true || active === 1 || String(active).toLowerCase() === 'true',
      legend: String(field(handle, 'legend') ?? ''),
      page: int(field(location, 'page')) ?? 0, index: int(field(location, 'index')) ?? 0,
      group: String(field(location, 'group') ?? ''), type: String(field(handle, 'type') ?? ''),
      level: levels.find((l) => l != null) ?? null,
    };
  });
}

/** A level in a property Titan read: a number, or an object with one in it. */
export function parseLevel(text) {
  let value;
  try { value = JSON.parse(text); } catch { value = text.trim(); }
  const find = (v) => {
    if (v && typeof v === 'object') {
      for (const [k, inner] of Object.entries(v)) {
        if (!/level|value/i.test(k)) continue;
        const found = find(inner);
        if (found != null) return found;
      }
      return null;
    }
    return asLevel(v);
  };
  return find(value);
}

/** The palette named for a colour temperature ("3200K", "Tungsten 3200 K", "3200"). */
export function findPalette(palettes, kelvin) {
  const withK = new RegExp(`(?<![0-9])${kelvin}\\s*[kK](?![a-zA-Z])`);
  const bare = new RegExp(`(?<![0-9.])${kelvin}(?![0-9])`);
  return palettes.find((p) => withK.test(p.legend)) ?? palettes.find((p) => bare.test(p.legend)) ?? null;
}
export const legendKelvin = (legend) => int(/(?<![0-9])([0-9]{4,5})\s*[kK](?![a-zA-Z])/.exec(legend)?.[1]);

/** What Titan said went wrong, short. */
const why = ({ status, body }) => {
  const said = body.trim().startsWith('<') ? '' : body.trim().slice(0, 200);
  return `Titan answered ${status}${said ? `: ${said}` : ''}`;
};

export class Titan {
  /** `ports` are for the tests. The address is the PC TitanDeck Host is on. */
  constructor({ viaHost = VIA_HOST_PORT, direct = DIRECT_PORT } = {}) {
    this.ports = { viaHost, direct };
    this.address = null;
    /** Which way calls go: the heartbeat chooses, never a failed press. */
    this.port = viaHost;
  }

  /** {ok, error, body}. Never throws. */
  async get(path, timeout = 800, port = this.port) {
    if (!this.address) return { ok: false, error: 'No Titan PC set', body: '' };
    try {
      const answer = await request(`http://${this.address}:${port}/titan/${path}`, { timeout });
      return answer.status === 200 ? { ok: true, error: null, body: answer.body } : { ok: false, error: why(answer), body: answer.body };
    } catch (error) {
      return { ok: false, error: error.code === 'ETIMEDOUT' ? "Titan didn't answer in time" : "Can't reach Titan", body: '', network: true };
    }
  }

  script(path, timeout) { return this.get(`script/2/${path}`, timeout); }

  /** One action. */
  async perform(action) {
    const path = actionPath(action);
    return path ? this.script(path) : { ok: false, error: "This key's action isn't one the Pi can do" };
  }

  /** Finds the way to Titan that answers: through the Host, or direct when
   * `host` (a promise of its answer) comes to nothing. */
  async heartbeat(host) {
    const answers = async (port) => (await this.get('get/System/SoftwareVersion', 1000, port)).ok;
    const viaHost = answers(this.ports.viaHost);
    const useHost = Boolean(await host) || await viaHost;
    this.port = useHost ? this.ports.viaHost : this.ports.direct;
    return useHost ? viaHost : answers(this.port);
  }

  async handles(group, page = null) {
    const answer = await this.get(`handles${group ? `/${group}` : ''}${page == null ? '' : `/${page}`}`, 2500);
    return answer.ok ? parseHandles(answer.body) : null;
  }

  /** The WebAPI user's own selection, so colour keys act on these fixtures. */
  async selectFixtures(fixtures) {
    const cleared = await this.script('Selection/Context/Global/Clear');
    if (!cleared.ok || !fixtures.length) return cleared;
    return this.script(`Selection/Context/Global/SelectFixturesFromHandles?handleList_userNumberList=${encodeURIComponent(fixtures.join(','))}`);
  }

  clearSelection(everyUser = false) {
    return this.script(`Programmer/Editor/ClearSelection?disable=false&clearAllProgrammers=${everyUser}`);
  }

  clearProgrammers() { return this.script('Programmer/Editor/ClearAll?presets=false&allProgrammers=true'); }

  async colourTemperature(kelvin) {
    const palettes = await this.handles('Colours');
    if (!palettes) return { ok: false, error: "Couldn't read Titan's colour palettes" };
    const palette = findPalette(palettes, kelvin);
    if (palette?.titanId == null) return { ok: false, error: `No colour palette named ${kelvin}K in Titan: record one with ${kelvin}K in its name` };
    return this.script(`Palette/ApplyPalette?handle_titanId=${palette.titanId}&usePaletteTimes=false`);
  }

  async setMaster(titanId, level) {
    const value = number(clamp01(level));
    let last;
    for (const path of [
      `Masters/SetMaster?handle_titanId=${titanId}&value_level=${value}`,
      `Group/SetGroupHandleFaderLevel?handle_titanId=${titanId}&value_level=${value}&accuracy=1`,
      `Playbacks/SetPlaybackLevel?srcHandle_titanId=${titanId}&level_level=${value}`,
    ]) {
      last = await this.script(path);
      if (last.ok || last.network) return last;
    }
    return last;
  }

  /** Titan only gives a master's level while this user is connected to it. */
  async masterLevel(titanId) {
    if (!(await this.script(`Masters/ConnectToMaster?handle_titanId=${titanId}`)).ok) return null;
    const answer = await this.get('get/2/Masters/ConnectedMasterLevel');
    await this.script('Masters/DisconnectMaster');
    return answer.ok ? parseLevel(answer.body) : null;
  }
}
