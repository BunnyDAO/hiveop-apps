import { BrowserWindow, dialog, ipcMain, shell, type WebContents } from 'electron';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { randomUUID } from 'node:crypto';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import { localLauncher } from './localCheckout';

const run = promisify(execFile);
const macTerminal = [
  'on run argv',
  'set folderName to item 1 of argv',
  'set claudeExe to item 2 of argv',
  'tell application "Terminal"',
  'activate',
  'do script "cd -- " & quoted form of folderName & " && " & quoted form of claudeExe',
  'end tell',
  'end run',
].join('\n');

export function installCheckoutHost(site: string, current: () => WebContents | undefined, tools: () => {claude: string | null; git: string | null; path: string}) {
  const launch = localLauncher();
  ipcMain.handle('hiveop:local-checkout', async (event, remote: unknown) => {
    const frame = event.senderFrame;
    const trusted = () => !!frame && !frame.isDestroyed() && event.sender === current() &&
      frame === event.sender.mainFrame && new URL(frame.url).origin === site;
    if (!trusted()) return 'unavailable';
    const parent = BrowserWindow.fromWebContents(event.sender);
    const {claude, git: gitBin, path: toolPath} = tools();
    if (!parent || !claude || !path.isAbsolute(claude) || !gitBin || !path.isAbsolute(gitBin)) return 'unavailable';
    // Never inherit a different checkout from a parent process.
    const clean = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^GIT_/i.test(k)));
    const env = { ...clean, PATH: toolPath, GIT_TERMINAL_PROMPT: '0' };
    // No login shell, repository scripts, implicit fetch, or autostash.
    const git = async (cwd: string, ...args: string[]) =>
      (await run(gitBin, ['-c', 'core.hooksPath=' + os.devNull, ...args],
        {cwd, env, timeout: 60000, maxBuffer: 1024 * 1024})).stdout.trim();
    return launch(remote, {
      async pick() {
        const result = await dialog.showOpenDialog(parent, {title: 'Choose a trusted GitHub checkout', properties: ['openDirectory']});
        return result.canceled ? null : result.filePaths[0] ?? null;
      },
      origin: dir => git(dir, 'remote', 'get-url', 'origin'),
      head: dir => git(dir, 'rev-parse', '--verify', 'HEAD^{commit}'),
      async consent(repo, dir, sha) {
        if (!trusted()) return false;
        const choice = await dialog.showMessageBox(parent, {
          type: 'question', buttons: ['Cancel', 'Open Claude Code'], defaultId: 0, cancelId: 0,
          message: 'Start on this computer in ' + repo + '?',
          detail: dir + '\n\nA separate branch starts at ' + sha.slice(0, 10) + ' in ~/HiveOp Worktrees. Uncommitted edits stay in the original folder. Only continue if you trust this project and its configuration. Your Claude account applies. No HiveOp machine starts. Check the workspace on the plugin before joining.',
        });
        return choice.response === 1 && trusted();
      },
      async prepare(dir, sha) {
        if (!trusted()) throw new Error('closed');
        const key = randomUUID();
        const root = path.join(os.homedir(), 'HiveOp Worktrees');
        await mkdir(root, {recursive: true, mode: 0o700});
        const dest = path.join(root, key);
        await git(dir, 'worktree', 'add', '-b', 'hiveop/' + key, dest, sha);
        return dest;
      },
      async launch(dir) {
        if (!trusted()) throw new Error('closed');
        try {
          if (process.platform === 'darwin') {
            await run('/usr/bin/osascript', ['-e', macTerminal, dir, claude], {timeout: 30000});
          } else if (process.platform === 'win32') {
            if (!claude.endsWith('.exe')) throw new Error('Native binary required');
            await run('wt.exe', ['-d', dir, claude], {env, timeout: 30000});
          } else {
            // A terminal emulator may remain active for the session.
            const {spawn} = await import('node:child_process');
            const child = spawn('x-terminal-emulator', ['-e', claude], {cwd: dir, env, detached: true, stdio: 'ignore'});
            await new Promise<void>((resolve, reject) => {child.once('error', reject); child.once('spawn', resolve);});
            child.unref();
          }
        } catch (error) {
          // Keep the new branch recoverable if the terminal is unavailable.
          await shell.openPath(dir);
          throw error;
        }
      },
    });
  });
}
