// Runs the CryptPad that install.sh built, on its own ports, until stopped.
//
//   CRYPTPAD_WORK=dir node tests/chrome/serve.mjs
import { spawn } from "node:child_process";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const ORIGIN = "http://localhost:3000";
export const SANDBOX_ORIGIN = "http://localhost:3001";

const here = dirname(fileURLToPath(import.meta.url));
export const workDir = () => resolve(process.env.CRYPTPAD_WORK ?? join(here, ".work"));

// `server` is the child that must be the one answering.
async function ready(server) {
  for (let attempt = 0; attempt < 120; attempt += 1) {
    if (server.exitCode !== null) {
      throw new Error(`CryptPad exited with ${server.exitCode}; is its port in use?`);
    }
    const response = await fetch(`${ORIGIN}/`).catch(() => null);
    if (response?.ok) {
      return;
    }
    await new Promise((done) => setTimeout(done, 500));
  }
  throw new Error("CryptPad did not answer on its port");
}

export async function start() {
  const server = spawn("node", ["server.js"], {
    cwd: join(workDir(), "opt", "current", "app"),
    detached: true,
    stdio: "ignore",
  });
  // The server forks its workers, so the whole group is stopped.
  const stop = () => {
    try {
      process.kill(-server.pid, "SIGTERM");
    } catch {
      // Already gone.
    }
  };
  try {
    await ready(server);
  } catch (error) {
    stop();
    throw error;
  }
  return { stop };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { stop } = await start();
  for (const signal of ["SIGINT", "SIGTERM"]) {
    process.on(signal, () => {
      stop();
      process.exit(0);
    });
  }
  console.log(`CryptPad is serving ${ORIGIN}`);
}
