# MA3 rig

Runs grandMA3 onPC on a GitHub Windows runner and drives it. Throwaway branch: never merge it.

A push to `claude/ma3-rig` runs everything, in file-name order, and uploads `rig-results`
(`probes/<name>.txt`, `outside/<name>.txt`, `shots/`, `summary.json`).

- `probes/NN_name.lua` runs inside MA3 on its Timer thread. It gets `P`:
  `P.log(...)`, `P.try('label', fn, ...)`, `P.props(obj)`, `P.kids(obj)`, `P.after(seconds, fn)`, `P.js(value)`.
  The probe ends when its chunk has returned and no `P.after` is waiting.
- `outside/NN_name.py` (or `.ps1`) runs on the runner next to MA3. `from rigctl import lua, out, shot`:
  `lua("return Version()")` runs a chunk inside MA3 and returns its value.
  `from td import connect` talks to our own console code in `files/td`.
- `from fresh import fresh, answer`: `td = fresh()` loads the show saved after the first patch, closes any open
  question and connects our link; `answer(["Cancel"])` presses that button on whatever is open.
- `files/starter/*.lua` are the shipped Starter with a recipe filled in. `skip.txt` lists the steps not to run.
- `timeout 120` in the first 400 characters sets a step's limit (60 s otherwise). A step that freezes
  or crashes MA3 is recorded, MA3 is started again, and the next step runs.
- `run.py` installs and starts onPC and types the one line that loads `boot.lua`.

Nothing of MA's may leave the runner: no installer, library, show or script in artifacts, caches or commits.
