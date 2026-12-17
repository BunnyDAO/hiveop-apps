// Wires the computer helper (ADR-0062, cch-01) into the running app: a 0700
// folder under userData, the helper spawned with its socket there, a
// connection once the socket answers. macOS only; nothing asks for a grant
// here (that is cch-04).
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { createHelperSupervisor, helperPath, type HelperConn } from './computerHelper';

/** Where the helper listens (0600 socket in a 0700 folder under userData). */
export function helperSocketPath(userData: string): string {
  return path.join(userData, 'helper', 'h.sock');
}

/**
 * ADR-0062 / CLI PROTOCOL.md "Computer helper": the managed bridge finds the
 * helper through WENRWA_COMPUTER_HELPER_SOCKET. macOS only; the CLI refuses a
 * path that is not absolute or is 104+ bytes, so only pass one that fits.
 */
export function helperSocketEnv(platform: NodeJS.Platform, sock: string | null): Record<string, string> {
  if (platform !== 'darwin' || !sock || !path.isAbsolute(sock) || Buffer.byteLength(sock) >= 104) return {};
  return { WENRWA_COMPUTER_HELPER_SOCKET: sock };
}

export function createComputerHelperHost(o: { userData: string; packaged: boolean; resourcesPath: string; appRoot: string; log: (m: string) => void }) {
  const dir = path.join(o.userData, 'helper');
  const sock = helperSocketPath(o.userData);
  const bin = helperPath(o);

  const sup = createHelperSupervisor({
    spawn() {
      fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
      fs.chmodSync(dir, 0o700);
      const child = spawn(bin, ['--socket', sock], { stdio: ['ignore', 'ignore', 'pipe'] });
      child.stderr?.on('data', (b: Buffer) => o.log(`helper: ${b.toString().trim()}`));
      child.on('error', (e) => o.log(`helper spawn: ${e.message}`));
      return {
        kill: () => { child.kill(); },
        onExit: (cb) => { child.on('exit', (code) => cb(code)); },
      };
    },
    async connect(): Promise<HelperConn> {
      for (let i = 0; i < 50; i++) {
        try {
          return await new Promise<HelperConn>((resolve, reject) => {
            const s = net.createConnection(sock);
            s.once('connect', () => resolve(s));
            s.once('error', reject);
          });
        } catch {
          await new Promise((r) => setTimeout(r, 100));
        }
      }
      throw new Error('helper socket never answered');
    },
    log: o.log,
  });

  return {
    available: () => process.platform === 'darwin' && fs.existsSync(bin),
    start: () => sup.start(),
    stop: () => sup.stop(),
    request: sup.request,
  };
}
