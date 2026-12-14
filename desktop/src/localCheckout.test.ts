import { expect, it, vi } from 'vitest';
import { githubRepository, localLauncher } from './localCheckout';
import path from 'node:path';

const repo = 'https://github.com/Acme/Atlas.git';
const dir = path.resolve('atlas');
const actions = () => ({
  pick: vi.fn(async () => dir), origin: vi.fn(async () => 'git@github.com:acme/atlas.git'),
  head: vi.fn(async () => 'a'.repeat(40)), consent: vi.fn(async () => true),
  prepare: vi.fn(async () => dir + '-work'), launch: vi.fn(async () => undefined),
});

it('rejects non-GitHub, credential-bearing, path traversal and extra arguments', () => {
  for (const s of ['https://github.com.evil/acme/atlas', 'https://x@github.com/a/b', repo + '/..', repo + ' -x', repo + '?key=1', 'file:///a/b', 'git@github.com:foo/..']) expect(githubRepository(s)).toBeNull();
});
it('pins a consented revision, with no path in the result', async () => {
  const act = actions();
  expect(await localLauncher()(repo, act)).toBe('opened');
  expect(act.prepare).toHaveBeenCalledWith(dir, 'a'.repeat(40));
  expect(act.launch).toHaveBeenCalledWith(dir + '-work');
});
it('does no work on cancellation or mismatch during confirmation', async () => {
  const act = actions();
  act.consent.mockResolvedValueOnce(false);
  expect(await localLauncher()(repo, act)).toBe('cancelled');
  act.origin.mockResolvedValueOnce(repo).mockResolvedValueOnce('git@github.com:acme/other');
  expect(await localLauncher()(repo, act)).toBe('wrong-repo');
  expect(act.prepare).not.toHaveBeenCalled();
  expect(act.launch).not.toHaveBeenCalled();
});
it('deduplicates overlapping native launch requests', async () => {
  const start = localLauncher(), act = actions();
  const first = start(repo, act);
  expect(await start(repo, act)).toBe('busy');
  await first;
  expect(act.launch).toHaveBeenCalledTimes(1);
});

it('stops if the branch moves while the dialog is open', async () => {
  const act = actions();
  act.head.mockResolvedValueOnce('a'.repeat(40)).mockResolvedValueOnce('b'.repeat(40));
  expect(await localLauncher()(repo, act)).toBe('wrong-repo');
  expect(act.prepare).not.toHaveBeenCalled();
  expect(act.launch).not.toHaveBeenCalled();
});

it('reports failure without a path, retry or cloud fallback', async () => {
  const act = actions();
  act.launch.mockRejectedValueOnce(new Error(dir));
  expect(await localLauncher()(repo, act)).toBe('failed');
  expect(act.launch).toHaveBeenCalledTimes(1);
  expect(act.prepare).toHaveBeenCalledTimes(1);
});
