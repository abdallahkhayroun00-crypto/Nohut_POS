import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { verifyReleaseSource } from './verify-source.mjs';

function fixture(t) {
  const cwd = mkdtempSync(join(tmpdir(), 'nohut-release-test-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  git('init'); git('config', 'user.name', 'Synthetic QA'); git('config', 'user.email', 'qa@example.invalid');
  for (const p of ['flutter_desktop', 'flutter_personel', 'pwa']) mkdirSync(join(cwd, p));
  for (const p of ['flutter_desktop', 'flutter_personel']) writeFileSync(join(cwd, p, 'pubspec.yaml'), 'version: 2.0.0+14\n');
  writeFileSync(join(cwd, 'pwa/package.json'), '{"version":"2.0.0"}');
  git('add', '.'); git('-c', 'commit.gpgsign=false', 'commit', '-m', 'Synthetic version fixture');
  return { cwd, git, sha: git('rev-parse', 'HEAD') };
}

test('existing lightweight tag binds all version facts to built source, always draft', t => {
  const f = fixture(t); f.git('tag', 'v2.0.0');
  const r = verifyReleaseSource({ ...f, tag: 'v2.0.0' });
  assert.equal(r.sourceRevision, f.sha); assert.equal(r.publication, 'draft');
  assert.equal(r.versions.flutter_desktop.build, '14');
});
test('annotated release-candidate tags resolve to their commit', t => {
  const f = fixture(t); f.git('-c', 'tag.gpgsign=false', 'tag', '-a', 'v2.0.0-rc.1', '-m', 'Synthetic RC');
  assert.equal(verifyReleaseSource({ ...f, tag: 'v2.0.0-rc.1' }).sourceRevision, f.sha);
});
test('manual tag for different commit is refused', t => {
  const f = fixture(t); f.git('tag', 'v2.0.0');
  writeFileSync(join(f.cwd, 'later.txt'), 'synthetic'); f.git('add', '.');
  f.git('-c', 'commit.gpgsign=false', 'commit', '-m', 'Different source');
  assert.throws(() => verifyReleaseSource({ ...f, sha: f.git('rev-parse', 'HEAD'), tag: 'v2.0.0' }), /different source commit/);
});
test('missing tag, malformed input and incorrect checkout are refused without mutations', t => {
  const f = fixture(t);
  assert.throws(() => verifyReleaseSource({ ...f, tag: 'v2.0.0' }), /already exist/);
  for (const tag of ['--help', 'v2.0.0;echo', 'v2', 'v2.0.0/test']) assert.throws(() => verifyReleaseSource({ ...f, tag }), /Expected v/);
  assert.throws(() => verifyReleaseSource({ ...f, tag: 'v2.0.0', sha: 'a'.repeat(40) }), /Checked-out/);
  assert.equal(f.git('tag', '--list'), ''); assert.equal(f.git('status', '--porcelain'), '');
});
test('each product must match tag version before any release build', t => {
  for (const project of ['flutter_desktop', 'flutter_personel', 'pwa']) {
    const f = fixture(t); f.git('tag', 'v2.0.1');
    assert.throws(() => verifyReleaseSource({ ...f, tag: 'v2.0.1' }), /version differs/);
    const path = join(f.cwd, project, project === 'pwa' ? 'package.json' : 'pubspec.yaml');
    writeFileSync(path, project === 'pwa' ? '{"version":"1.0.0"}' : 'version: 1.0.0+1\n');
    f.git('add', '.'); f.git('-c', 'commit.gpgsign=false', 'commit', '-m', 'Mismatched version');
    f.git('tag', 'v2.0.0');
    assert.throws(() => verifyReleaseSource({ ...f, sha: f.git('rev-parse', 'HEAD'), tag: 'v2.0.0' }), new RegExp(`${project === 'pwa' ? 'PWA' : project} version differs`));
  }
});
