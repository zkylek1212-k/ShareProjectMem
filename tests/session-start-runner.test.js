"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { pathToFileURL } = require("node:url");
const { spawnSync } = require("node:child_process");

const root = path.resolve(__dirname, "..");
const temp = fs.mkdtempSync(path.join(os.tmpdir(), "shared memory hook "));
const launcher = path.join(root, "scripts", "session-start.js");
const env = {
  ...process.env,
  CLAUDE_PLUGIN_ROOT: root,
  GIT_CONFIG_GLOBAL: path.join(temp, "git config"),
  GIT_CONFIG_NOSYSTEM: "1",
};

try {
  const memory = path.join(temp, ".project-memory");
  fs.mkdirSync(memory);
  fs.writeFileSync(
    path.join(memory, "status.sh"),
    "#!/usr/bin/env bash\nprintf 'MEMORY_HOOK_OK\\n'\n",
    "utf8",
  );

  const run = (cwd) => spawnSync(process.execPath, [launcher], {
    cwd,
    encoding: "utf8",
    env,
  });

  const result = run(temp);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /MEMORY_HOOK_OK/);

  // Antigravity: runs in the plugin folder, gets the workspace on stdin, answers with JSON
  const agy = (input, runnerEnv = env) =>
    spawnSync(process.execPath, [launcher, "--antigravity"], {
      cwd: root,
      encoding: "utf8",
      input: JSON.stringify(input),
      env: runnerEnv,
    });
  const injected = agy({ workspacePaths: [pathToFileURL(temp).href] });
  assert.equal(injected.status, 0, injected.stderr);
  assert.match(JSON.parse(injected.stdout).injectSteps[0].systemMessage.systemMessage, /MEMORY_HOOK_OK/);
  const none = agy({ workspacePaths: [os.tmpdir()] });
  assert.deepEqual(JSON.parse(none.stdout), {}, "no memory in the workspace -> inject nothing");

  const main = path.join(temp, "main repo");
  const linked = path.join(temp, "linked checkout");
  const git = (...args) => {
    const result = spawnSync("git", args, {
      cwd: temp,
      encoding: "utf8",
      env,
    });
    assert.equal(result.status, 0, result.stderr);
  };
  git("init", "-q", main);
  git("-C", main, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "init");
  git("-C", main, "worktree", "add", "-qb", "linked", linked);
  const mainMemory = path.join(main, ".project-memory");
  fs.mkdirSync(mainMemory);
  fs.writeFileSync(path.join(mainMemory, "status.sh"),
    '#!/usr/bin/env bash\nprintf "LINKED_MEMORY_OK\\nCaller: %s\\n" "$SPM_CALLER_ROOT"\n');
  const linkedResult = run(linked);
  assert.equal(linkedResult.status, 0, linkedResult.stderr);
  assert.match(linkedResult.stdout, /LINKED_MEMORY_OK\nCaller: .*linked checkout/);
  const linkedInjection = agy({ workspacePaths: [pathToFileURL(linked).href] });
  assert.equal(linkedInjection.status, 0, linkedInjection.stderr);
  assert.match(JSON.parse(linkedInjection.stdout).injectSteps[0].systemMessage.systemMessage,
    /LINKED_MEMORY_OK\nCaller: .*linked checkout/);
  if (process.platform === "win32") {
    const found = spawnSync("where.exe", ["git.exe"], { encoding: "utf8", env });
    assert.equal(found.status, 0, found.stderr);
    // Git Bash exposes POSIX path entries to node.exe as Windows paths.
    const gitRoot = found.stdout.trim().split(/\r?\n/)
      .flatMap((gitPath) => [path.resolve(gitPath, "../.."), path.resolve(gitPath, "../../..")])
      .find((dir) => fs.existsSync(path.join(dir, "usr/bin/bash.exe")));
    assert.ok(gitRoot, "Git for Windows installation must contain usr/bin/bash.exe");
    const pathVar = Object.keys(env).find((key) => key.toLowerCase() === "path");
    const stripped = {
      ...env,
      GIT_BASH: path.join(gitRoot, "usr/bin/bash.exe"),
      [pathVar]: [path.join(gitRoot, "cmd"), path.join(process.env.SystemRoot, "System32")].join(path.delimiter),
    };
    const result = agy({ workspacePaths: [pathToFileURL(linked).href] }, stripped);
    assert.equal(result.status, 0, result.stderr);
    assert.match(JSON.parse(result.stdout).injectSteps[0].systemMessage.systemMessage,
      /LINKED_MEMORY_OK\nCaller: .*linked checkout/);
  }
  console.log("session-start runner OK");
} finally {
  fs.rmSync(temp, { recursive: true, force: true });
}
