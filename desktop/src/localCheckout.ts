import path from 'node:path';

export type CheckoutResult = 'opened' | 'cancelled' | 'wrong-repo' | 'unavailable' | 'busy' | 'failed';

/** The renderer may only name a GitHub repository. It cannot pass a command,
 * working directory, branch, token, prompt or terminal arguments. */
export function githubRepository(raw: unknown): string | null {
  if (typeof raw !== 'string' || raw.length > 256 || /[\s?#]/.test(raw)) return null;
  const match = /^(?:https:\/\/github\.com\/|git@github\.com:|ssh:\/\/git@github\.com\/)([A-Za-z0-9-]+)\/([A-Za-z0-9_.-]+?)\/?$/i.exec(raw);
  if (!match) return null;
  const repo = match[2].replace(/\.git$/i, '');
  if (!repo || /^\.+$/.test(repo)) return null;
  return (match[1] + '/' + repo).toLowerCase();
}

interface LocalActions {
  pick(): Promise<string | null>;
  origin(dir: string): Promise<string>;
  head(dir: string): Promise<string>;
  consent(repo: string, dir: string, revision: string): Promise<boolean>;
  prepare(dir: string, revision: string): Promise<string>;
  launch(dir: string): Promise<void>;
}

export function localLauncher() {
  let busy = false;
  return async (remote: unknown, ops: LocalActions): Promise<CheckoutResult> => {
    if (busy) return 'busy';
    const repo = githubRepository(remote);
    if (!repo) return 'wrong-repo';
    busy = true;
    try {
      const dir = await ops.pick();
      if (!dir) return 'cancelled';
      if (!path.isAbsolute(dir) || githubRepository(await ops.origin(dir)) !== repo) return 'wrong-repo';
      const revision = await ops.head(dir);
      if (!/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(revision)) return 'failed';
      if (!await ops.consent(repo, dir, revision)) return 'cancelled';
      // Recheck the checkout after the user returns from the native dialog.
      if (githubRepository(await ops.origin(dir)) !== repo || await ops.head(dir) !== revision) return 'wrong-repo';
      const checkout = await ops.prepare(dir, revision);
      await ops.launch(checkout);
      return 'opened';
    } catch {
      // Paths and command output stay off the renderer and out of telemetry.
      return 'failed';
    } finally {
      busy = false;
    }
  };
}
