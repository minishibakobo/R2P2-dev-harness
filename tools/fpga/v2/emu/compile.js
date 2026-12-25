// コンパイラーの wasm を node で走らせる (emu_build.rb の compile_wasm)。使い方: node compile.js <compiler.js> <dir>。dir の *.rb を *.mrb に
const fs = require("fs"), path = require("path");
const [compiler, dir] = process.argv.slice(2);
globalThis.fetch = undefined; // 古い emscripten は node に fetch があるとブラウザだと思う
const createMrbc = new Function("require", "__dirname", "module", "exports", fs.readFileSync(compiler, "utf8") + "\nreturn createMrbc;")(require, __dirname, {}, {});
(async () => {
  for (const f of fs.readdirSync(dir).filter((n) => n.endsWith(".rb")).sort()) {
    const m = await createMrbc({ print: () => {}, printErr: (l) => console.log(f + "\t" + l) });
    m.FS.writeFile("app.rb", fs.readFileSync(path.join(dir, f)));
    if (m._emu_compile() === 0) fs.writeFileSync(path.join(dir, f.replace(/rb$/, "mrb")), m.FS.readFile("out.mrb"));
  }
})().catch((e) => { console.log("error " + (e && e.stack || e)); process.exit(1); });
