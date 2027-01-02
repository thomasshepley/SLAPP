// The service's files: the pairing (with the Host's token), the deck's
// layout and the settings. Only this service can read them, and the token
// never goes to the page.
import fs from 'node:fs';
import path from 'node:path';

export class Store {
  constructor(folder) {
    this.folder = folder;
    fs.mkdirSync(folder, { recursive: true, mode: 0o700 });
  }

  /** What's in <name>.json, or null (a damaged file reads as none). */
  read(name) {
    try { return JSON.parse(fs.readFileSync(path.join(this.folder, `${name}.json`), 'utf8')); } catch { return null; }
  }

  /** Whole or not at all: a cart loses its power without warning. */
  write(name, value) {
    const file = path.join(this.folder, `${name}.json`);
    const handle = fs.openSync(`${file}.tmp`, 'w', 0o600);
    try {
      fs.writeFileSync(handle, JSON.stringify(value));
      fs.fsyncSync(handle);
    } finally {
      fs.closeSync(handle);
    }
    fs.renameSync(`${file}.tmp`, file);
  }

  remove(name) { fs.rmSync(path.join(this.folder, `${name}.json`), { force: true }); }
}
