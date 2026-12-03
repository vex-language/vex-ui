import { fileURLToPath } from "node:url";

/** The fake tools, run with this Node. */
export const fakeCli = {
  command: process.execPath,
  args: [fileURLToPath(new URL("../fixtures/fake-cli.mjs", import.meta.url))],
};

/** Runs [fn] with the environment variables in [env] set. */
export async function withEnv(env, fn) {
  const saved = {};
  for (const [k, v] of Object.entries(env)) {
    saved[k] = process.env[k];
    process.env[k] = v;
  }
  try {
    return await fn();
  } finally {
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  }
}
