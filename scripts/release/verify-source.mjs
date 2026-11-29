import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

// Read-only preflight. Never creates/moves a tag or publishes a release.
export function verifyReleaseSource({ cwd = process.cwd(), tag, sha }) {
  const match = /^v(\d+\.\d+\.\d+)(?:-(?:alpha|beta|rc)\.\d+)?$/.exec(tag ?? '');
  if (!match) throw new Error('Expected vMAJOR.MINOR.PATCH[-alpha.N|-beta.N|-rc.N]');
  if (!/^[a-f0-9]{40}$/.test(sha ?? '')) throw new Error('Expected full source commit SHA');
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  if (git('rev-parse', 'HEAD') !== sha) throw new Error('Checked-out source differs from requested SHA');
  let tagged;
  try { tagged = git('rev-parse', '--verify', `refs/tags/${tag}^{commit}`); }
  catch { throw new Error('Release tag must already exist; preflight never creates tags'); }
  if (tagged !== sha) throw new Error('Release tag points to a different source commit');
  const versions = {};
  for (const project of ['flutter_desktop', 'flutter_personel']) {
    const text = readFileSync(resolve(cwd, project, 'pubspec.yaml'), 'utf8');
    const version = /^version:\s*(\d+\.\d+\.\d+)(?:\+(\d+))?\s*$/m.exec(text);
    if (!version || version[1] !== match[1]) throw new Error(`${project} version differs from release tag`);
    versions[project] = { version: version[1], build: version[2] ?? null };
  }
  const pwa = JSON.parse(readFileSync(resolve(cwd, 'pwa/package.json'), 'utf8')).version;
  if (pwa !== match[1]) throw new Error('PWA version differs from release tag');
  versions.pwa = { version: pwa };
  return { schemaVersion: 1, tag, sourceRevision: sha, versions, publication: 'draft', acceptance: 'pending' };
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try { console.log(JSON.stringify(verifyReleaseSource({ tag: process.env.RELEASE_TAG, sha: process.env.RELEASE_SHA }), null, 2)); }
  catch (error) { console.error(`Release preflight refused: ${error.message}`); process.exitCode = 1; }
}
