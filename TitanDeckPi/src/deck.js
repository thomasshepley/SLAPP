// The decks on the screen: which page each shows, what its keys read, and
// the keys that only change the page (Deck/DeckSessionController.swift).
// A wide screen shows several decks side by side; they share one selection
// and one keypad line.
import * as pages from './pages.js';
import { COLOURS, geometry } from './profile.js';
import { percentText, secondsText } from './pages.js';
import { selectionStrip, selectionText } from './keys.js';

/** Overlays that come up by themselves, and go when the selection does. */
const FOLLOWS_SELECTION = new Set(['selection', 'colour']);

export class Deck {
  /** `facts` is what the keys show, kept up to date by the engine. */
  constructor(profile, facts) {
    this.facts = facts;
    this.views = [];
    this.setProfile(profile);
  }

  setProfile(profile) {
    this.profile = profile;
    const count = Math.max(this.views.length, 1);
    this.views = [];
    this.setViews(count);
  }

  /** How many decks the screen has room for. */
  setViews(count) {
    const wanted = Math.min(Math.max(count, 1), Math.max(this.profile.pages.length, 1), 8);
    while (this.views.length < wanted) this.views.push(this.newView(this.views.length));
    this.views.length = wanted;
  }

  /** The first deck is the keypad, the second Quick Keys, then the rest in order. */
  newView(number) {
    const keypad = Math.max(pages.keypadPage(this.profile), 0);
    const quick = pages.quickKeysPage(this.profile);
    const order = [keypad, ...(quick >= 0 && quick !== keypad ? [quick] : [])];
    this.profile.pages.forEach((_, i) => { if (!order.includes(i)) order.push(i); });
    const home = order[number] ?? keypad;
    return { home, page: home, overlay: null, strip: 0, turn: 0 };
  }

  // --- Which page ---

  onKeypad(view) { return !view.overlay && view.page === pages.keypadPage(this.profile); }
  onQuickKeys(view) { return view.overlay?.kind === 'selection' || (!view.overlay && view.page === pages.quickKeysPage(this.profile)); }
  /** Another deck is for Quick Keys, whatever it's showing just now. */
  quickKeysBeside(view) {
    const quick = pages.quickKeysPage(this.profile);
    return this.views.some((v) => v !== view && (this.onQuickKeys(v) || (quick >= 0 && v.home === quick)));
  }
  elsewhere(view, test) { return this.views.some((v) => v !== view && test.call(this, v)); }

  showPage(view, page) {
    view.page = Math.min(Math.max(page, 0), this.profile.pages.length - 1);
    view.overlay = null;
    view.turn++;
  }

  show(view, kind, more = {}) {
    view.overlay = { kind, ...more };
    view.turn++;
    this.facts.opened?.(view.overlay);
  }

  /** Nothing Selected: the set in use's groups, or the sets to pick one. */
  showGroups(view) {
    const { chosen } = this.facts.groupSets;
    if (chosen == null) this.show(view, 'groupSets');
    else this.show(view, 'groups', { set: chosen });
  }

  menuTap(view) {
    const keypad = pages.keypadPage(this.profile);
    if (keypad < 0) return this.showPage(view, (view.page + 1) % this.profile.pages.length);
    if (this.onKeypad(view)) {
      if (this.facts.selected.length && !this.quickKeysBeside(view)) this.show(view, 'selection');
      else this.showGroups(view);
    } else if (this.elsewhere(view, this.onKeypad)) {
      // The keypad's already up beside this one: this deck's own page, or the menu.
      if (!view.overlay && view.page === view.home) this.show(view, 'menu');
      else this.showPage(view, view.home);
    } else this.showPage(view, keypad);
  }

  /** Something new is selected: Quick Keys come up, unless they're up already. */
  selectionArrived(view = this.views[0]) {
    if (view.overlay || this.onQuickKeys(view) || this.quickKeysBeside(view)) return;
    this.show(view, 'selection');
  }

  /** Nothing's selected any more: Quick Keys that came up by themselves go. */
  selectionGone() {
    for (const view of this.views) {
      if (view.overlay && FOLLOWS_SELECTION.has(view.overlay.kind)) this.showPage(view, view.page);
      view.strip = 0;
    }
  }

  pageFor(view) {
    const { profile, facts } = this, { overlay } = view;
    switch (overlay?.kind) {
      case 'menu': return pages.menuPage(profile);
      case 'selection': return pages.selectionPage(profile);
      case 'colour': return pages.colourPage(profile);
      case 'rig': return pages.rigPage(profile, facts.highlight);
      case 'masters': return pages.mastersPage(profile, facts.masters);
      case 'masterLevel': return pages.masterLevelPage(profile, facts.masters?.find((m) => m.titanId === overlay.titanId));
      case 'connect': return pages.connectPage(profile, view.page);
      case 'titanPages': return pages.titanPagesPage(profile, facts.cues, overlay.first);
      case 'titanCues': return pages.titanCuesPage(profile, facts.cues, overlay.page);
      case 'fade': return pages.fadePage(profile, overlay.slot, overlay.fadeOut);
      case 'groupSets': return pages.groupSetsPage(profile, facts.groupSets);
      case 'groups': return pages.groupsPage(profile, facts.groupSets, overlay.set, facts.groups.get(overlay.set));
      default: return this.onQuickKeys(view) ? pages.selectionPage(profile) : profile.pages[view.page];
    }
  }

  // --- Keys ---

  /** The key as it acts: the keypad's Clear is THRU while a number's being
   * typed with nothing selected, as on TitanDeck. */
  keysFor(view) {
    const { selected, line } = this.facts;
    return this.pageFor(view).keys.map((key) => {
      if (!this.onKeypad(view) || selected.length || !line || key.action?.type !== 'keypadClear') return key;
      return { ...key, label: 'THRU', action: { type: 'keypadThro' }, colorHex: COLOURS.page, sfSymbol: null, emoji: null };
    });
  }

  /** What Clear clears next: the line, the selection, then every programmer. */
  clearStep() { return this.facts.line ? 'line' : this.facts.selected.length ? 'selection' : 'programmers'; }

  /** Names a key as it was drawn. A press carries it back, so a key that
   * changed under the finger does nothing. */
  tag(view, key) {
    const step = key.action?.type === 'keypadClear' ? this.clearStep() : '';
    return `${view.turn}:${key.index}:${step}:${JSON.stringify(key.action)}`;
  }

  labelled(view, key, strip) {
    const { facts, profile } = this, { action } = key;
    const blank = !key.label.trim();
    switch (action?.type) {
      case 'mainMenu': return this.menuKey(view, key);
      case 'recallWorkspace':
        return blank ? { ...key, label: facts.workspaces.get(action.userNumber)?.trim() || `VIEW\n${action.userNumber}` } : key;
      case 'cueGo': {
        const cue = pages.cueOn(profile, action.slot);
        const active = Boolean(cue && facts.active.has(cue.titanId));
        return { ...key, active, label: !blank ? key.label : cue ? `GO\n${pages.cueTitle(cue)}` : `GO ${action.slot + 1}\n-` };
      }
      case 'cueFade': {
        const cue = pages.cueOn(profile, action.slot);
        const time = action.fadeOut ? cue?.fadeOut : cue?.fadeIn;
        return blank ? { ...key, label: `${action.fadeOut ? 'FADE OUT' : 'FADE IN'}\n${!cue ? '-' : time == null ? '?' : secondsText(time)}` } : key;
      }
      case 'playbackGo': return { ...key, active: facts.activeNumbers.has(action.userNumber) };
      case 'fireHandle': return { ...key, active: facts.active.has(action.titanId) };
      case 'flashSelection':
        return facts.level == null ? key : { ...key, label: `${percentText(facts.level)}\nHOLD 0%` };
      case 'colourTemperature':
        return facts.kelvin === action.kelvin ? { ...key, label: `${key.label.split('\n')[0]}\nNOW`, active: true } : key;
      case 'colourPresets': return facts.kelvin ? { ...key, label: `${key.label.split('\n')[0]}\n${facts.kelvin}K` } : key;
      case 'choice':
        if (action.choice !== 'strip') return key;
        return { ...key, label: strip.labels[action.slot] || (action.slot === 0 ? 'Nothing Selected' : '') };
      default: return key;
    }
  }

  menuKey(view, key) {
    const { selected } = this.facts;
    if (this.onKeypad(view)) {
      if (!selected.length) return { ...key, label: 'Nothing Selected' };
      return { ...key, label: `${selectionText(selected, 1)}${this.quickKeysBeside(view) ? '' : '\nQuick Keys'}` };
    }
    if (this.elsewhere(view, this.onKeypad)) {
      const atHome = !view.overlay && view.page === view.home;
      return { ...key, sfSymbol: atHome ? 'square.grid.2x2.fill' : 'arrow.turn.down.left', label: atHome ? 'Menu' : this.profile.pages[view.home].name };
    }
    return view.overlay || this.onQuickKeys(view) ? key : { ...key, label: this.pageFor(view).name };
  }

  /** A deck as the page draws it. `look(view, key)` adds held keys and results. */
  draw(number, look) {
    const view = this.views[number];
    const keys = this.keysFor(view);
    const slots = keys.filter((k) => k.action?.choice === 'strip').length;
    const strip = selectionStrip(this.facts.selected, view.strip, slots);
    return {
      name: this.pageFor(view).name, ...geometry(this.profile),
      keys: keys.map((raw) => {
        const key = this.labelled(view, raw, strip);
        const tag = this.tag(view, raw);
        const now = look(number, key, tag);
        const live = key.pressedStyle?.mode === 'live' && key.active;
        const style = now.held || now.latched || live ? key.pressedStyle : null;
        return {
          index: key.index, tag, label: style?.label || key.label,
          colour: now.held ? style?.colorHex ?? this.facts.heldColour : style?.colorHex ?? key.colorHex,
          symbol: style?.sfSymbol || key.sfSymbol, emoji: style?.emoji || key.emoji,
          acts: Boolean(key.action), active: Boolean(key.active), held: now.held, result: now.result,
          // Digits and page changes go at once; what reaches the desk waits
          // for a press that looks meant (public/app.js).
          instant: isLocal(key.action, this.clearStep()),
          sure: key.action?.type === 'keypadClear' && this.clearStep() === 'programmers',
          hold: key.action?.type === 'flashSelection',
        };
      }),
    };
  }

  /** A key that only changes what the deck shows. True if it was one. */
  local(view, action) {
    const { profile, facts } = this;
    switch (action.type) {
      case 'switchPage': this.showPage(view, action.value); return true;
      case 'nextPage': this.showPage(view, (view.page + 1) % profile.pages.length); return true;
      case 'previousPage': this.showPage(view, (view.page - 1 + profile.pages.length) % profile.pages.length); return true;
      case 'colourPresets': this.show(view, 'colour'); return true;
      case 'connectCue': this.show(view, 'connect'); return true;
      case 'cueFade':
        if (!pages.cueOn(profile, action.slot)) return false;
        this.show(view, 'fade', { slot: action.slot, fadeOut: action.fadeOut });
        return true;
      case 'choice': return this.choose(view, action);
      default: return false;
    }
  }

  choose(view, { choice, ...picked }) {
    const { facts, profile } = this, overlay = view.overlay ?? {};
    const { slot, fromConnect } = overlay;
    switch (choice) {
      case 'openRig': this.show(view, 'rig'); return true;
      case 'openMasters': this.show(view, 'masters'); return true;
      case 'openGroups': this.showGroups(view); return true;
      case 'intensity':
        if (view.page === pages.quickKeysPage(profile)) this.showPage(view, view.page);
        else this.show(view, 'selection');
        return true;
      case 'strip': {
        const slots = this.keysFor(view).filter((k) => k.action?.choice === 'strip').length;
        view.strip = selectionStrip(facts.selected, view.strip, slots).next;
        return true;
      }
      case 'assignSlot': this.show(view, 'titanPages', { slot: picked.slot, first: 0, fromConnect: true }); return true;
      case 'unassignSlot': this.setCue(picked.slot, null); return true;
      case 'titanPage': this.show(view, 'titanCues', { slot, page: picked.page, fromConnect }); return true;
      case 'morePages': this.show(view, 'titanPages', { slot, first: picked.from, fromConnect }); return true;
      case 'pickCue': {
        const cue = facts.cues.find((c) => c.titanId === picked.titanId);
        if (!cue) return true;
        const { titanId, page, index, legend } = cue;
        this.setCue(slot, { titanId, page, index, legend, fadeIn: null, fadeOut: null });
        this.show(view, 'connect');
        return true;
      }
      case 'pickMaster': this.show(view, 'masterLevel', { titanId: picked.titanId }); return true;
      case 'pickGroupSet':
        facts.groupSets.chosen = picked.set;
        facts.saveLayout?.();
        this.show(view, 'groups', { set: picked.set });
        return true;
      case 'changeGroupSet': this.show(view, 'groupSets'); return true;
      case 'back':
        if (overlay.kind === 'titanCues') this.show(view, 'titanPages', { slot, first: 0, fromConnect });
        else if (overlay.kind === 'titanPages') this.show(view, 'connect');
        else if (overlay.kind === 'masterLevel') this.show(view, 'masters');
        else this.showPage(view, view.page);
        return true;
      default: return false;
    }
  }

  /** Puts a cue on a GO key (null takes it off) and saves the layout. */
  setCue(slot, cue) {
    this.profile.cueSlots = this.profile.cueSlots.filter((s) => s.slot !== slot);
    if (cue) this.profile.cueSlots.push({ slot, cue });
    this.facts.saveLayout?.();
  }
}

const LOCAL = new Set(['keypadDigit', 'keypadAt', 'keypadThro', 'switchPage', 'nextPage', 'previousPage',
  'colourPresets', 'connectCue', 'cueFade', 'mainMenu', 'openSettings']);
const REACHES_TITAN = new Set(['pickGroup', 'masterLevel', 'fadeTime']);

/** Nothing reaches the desk from it. */
export function isLocal(action, clearStep) {
  if (!action) return true;
  if (action.type === 'choice') return !REACHES_TITAN.has(action.choice);
  return LOCAL.has(action.type) || (action.type === 'keypadClear' && clearStep === 'line');
}
