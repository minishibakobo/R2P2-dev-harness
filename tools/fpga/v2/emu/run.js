// エミュレーターの wasm を node で走らせ、起きたことの行を印字する (emu_build.rb の run)。使い方: node run.js <engine.js> <状態の dir>
const fs = require("fs"), path = require("path");
globalThis.require = require;
globalThis.__dirname = __dirname;
const [engine, dir] = process.argv.slice(2);
const fetch0 = globalThis.fetch;
globalThis.fetch = undefined; // 古い emscripten は node に fetch があるとブラウザだと思う
const createEmu = new Function("require", "__dirname", "module", "exports", fs.readFileSync(engine, "utf8") + "\nreturn createEmu;")(require, __dirname, {}, {});
createEmu({
  print: (l) => console.log(l), printErr: (l) => console.log("error " + l),
  preRun: [(m) => { m.FS.mkdir("/s"); for (const f of fs.readdirSync(dir)) m.FS.writeFile("/s/" + f, fs.readFileSync(path.join(dir, f))); }],
}).then((m) => {
  m._emu_start();
  const t = performance.now();
  let n = 0, ms = 0;
  while (!m._emu_done()) n += m._emu_step(ms += 16, -1, 100000000);
  console.log(`stat ${n} ${Math.round(n / (performance.now() - t) * 1000)}`);
}).catch((e) => { console.log("error " + (e && e.stack || e)); process.exit(1); });
