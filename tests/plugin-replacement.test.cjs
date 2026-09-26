const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const manifest = JSON.parse(fs.readFileSync(path.join(root, "manifest.json"), "utf8"));

test("manifest declares a built-in weather replacement without changing the plugin identity", () => {
  assert.equal(manifest.id, "io.github.daniellopez12.just-right-weather");
  assert.deepEqual(manifest.kinds, ["bar-widget"]);
  assert.deepEqual(manifest.omarchy, { clonedFrom: "omarchy.weather" });
  assert.equal(manifest.barWidget.allowMultiple, false);
});

test("native Omarchy registry replaces new installs and leaves existing layouts unchanged on rescan", () => {
  const shell = path.join(process.env.OMARCHY_PATH || "/usr/share/omarchy", "shell");
  const sources = {
    "host/PluginRegistry.qml": path.join(shell, "services/PluginRegistry.qml"),
    "Commons/Util.qml": path.join(shell, "Commons/Util.qml"),
    "shell.qml": path.join(__dirname, "e2e/replacement.qml"),
  };
  for (const file of ["/usr/bin/quickshell", ...Object.values(sources)])
    assert.ok(fs.existsSync(file), `Native replacement regression prerequisite missing: ${file}`);
  const work = fs.mkdtempSync(path.join(__dirname, "e2e/.runtime-replacement-"));
  try {
    for (const directory of ["host", "Commons", "home", "runtime", "bin"])
      fs.mkdirSync(path.join(work, directory), { mode: 0o700 });
    for (const [target, source] of Object.entries(sources)) {
      fs.copyFileSync(source, path.join(work, target));
      assert.deepEqual(fs.readFileSync(source), fs.readFileSync(path.join(work, target)));
    }
    fs.writeFileSync(path.join(work, "Commons/qmldir"), "module qs.Commons\nsingleton Util 1.0 Util.qml\n");
    const result = spawnSync("/usr/bin/quickshell", ["--no-color", "--path", path.join(work, "shell.qml")], {
      cwd: work,
      env: {
        HOME: path.join(work, "home"), PATH: path.join(work, "bin"),
        XDG_RUNTIME_DIR: "/proc/self/cwd/runtime",
        XDG_CONFIG_HOME: path.join(work, "home/config"),
        XDG_CACHE_HOME: path.join(work, "home/cache"),
        QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software",
        LANG: "C.UTF-8", WEATHER_TEST_MANIFEST: JSON.stringify(manifest),
      },
      encoding: "utf8", timeout: 10000, killSignal: "SIGKILL",
    });
    const output = result.stdout + result.stderr;
    assert.equal(result.error, undefined, output);
    assert.equal(result.status, 0, output);
    assert.doesNotMatch(output, /ERROR|REPLACEMENT_FAIL|TypeError|ReferenceError/, output);
    assert.match(output, /REPLACEMENT_PASS \d+ assertions/, output);
    console.log(output.match(/REPLACEMENT_PASS [^\n]+/)[0]);
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
});
