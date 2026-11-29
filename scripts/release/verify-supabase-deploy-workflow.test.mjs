import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const REPO_ROOT = path.resolve(import.meta.dirname, '..', '..');
const WORKFLOW_PATH = path.join(
  REPO_ROOT,
  '.github',
  'workflows',
  'nohut-supabase-production-deploy.yml',
);
const RUNBOOK_PATH = path.join(
  REPO_ROOT,
  'docs',
  'cloud-sync',
  'supabase-production-deploy.md',
);
const MIGRATIONS_DIR = path.join(REPO_ROOT, 'supabase', 'migrations');

test('production deploy workflow is strictly manual workflow_dispatch with explicit confirmation guard', () => {
  const yml = fs.readFileSync(WORKFLOW_PATH, 'utf8');

  assert.match(yml, /^on:\s*\n\s+workflow_dispatch:/m, 'must only trigger via workflow_dispatch');
  assert.doesNotMatch(yml, /^\s+(push|pull_request|schedule):/m, 'must never auto-run on push/PR/schedule');
  assert.match(yml, /default:\s*preflight_dry_run/, 'default mode must be read-only preflight_dry_run');
  assert.match(yml, /APPLY_PRODUCTION_MIGRATIONS/, 'must require explicit APPLY_PRODUCTION_MIGRATIONS confirmation');
  assert.match(yml, /supabase db push --remote --dry-run/, 'must run remote dry-run during preflight');
  assert.match(yml, /supabase db push --remote\b/, 'must target remote linked project on apply');
  assert.match(yml, /supabase migration list --linked/, 'must inspect and verify migration history');
  assert.match(yml, /::add-mask::\$\{SUPABASE_ACCESS_TOKEN\}/, 'must mask SUPABASE_ACCESS_TOKEN');
  assert.match(yml, /::add-mask::\$\{SUPABASE_DB_PASSWORD\}/, 'must mask SUPABASE_DB_PASSWORD');
  assert.match(yml, /::add-mask::\$\{NOHUT_VERIFY_AGENT_TOKEN\}/, 'must mask NOHUT_VERIFY_AGENT_TOKEN');
  assert.match(yml, /supabase db dump --linked --file/, 'must create and verify pre-migration backup before apply');
  assert.match(yml, /for fn in cloud-capabilities trendyol-proxy qr-publisher;/, 'must not deploy qr-publisher-check with --no-verify-jwt');
  assert.doesNotMatch(yml, /supabase\s+projects\s+create/i, 'must never create a new Supabase project');
  assert.doesNotMatch(yml, /NOHUT_TRENDYOL_PROXY_ENABLED\s*=\s*true/i, 'must never enable Trendyol proxy flag');
  assert.doesNotMatch(yml, /NOHUT_QR_PUBLISHER_ENABLED\s*=\s*true/i, 'must never enable QR publisher flag');
});

test('all local supabase/migrations/*.sql files have unique 14-digit timestamps in ascending order', () => {
  const files = fs
    .readdirSync(MIGRATIONS_DIR)
    .filter((f) => f.endsWith('.sql'))
    .sort();

  assert.ok(files.length >= 76, `expected at least 76 migrations, found ${files.length}`);
  const seen = new Map();
  let prev = '';
  for (const f of files) {
    const m = /^(\d{14})_[a-zA-Z0-9_]+\.sql$/.exec(f);
    assert.ok(m, `invalid migration filename: ${f}`);
    const ver = m[1];
    assert.ok(!seen.has(ver), `duplicate migration timestamp ${ver}: ${f} vs ${seen.get(ver)}`);
    seen.set(ver, f);
    assert.ok(ver > prev, `migrations out of order: ${ver} after ${prev}`);
    prev = ver;
  }
});

test('production deploy runbook exists and covers backup, dry-run, apply, verify, and rollback', () => {
  const md = fs.readFileSync(RUNBOOK_PATH, 'utf8');
  assert.match(md, /Pre-Migration Backup/i);
  assert.match(md, /preflight_dry_run/);
  assert.match(md, /APPLY_PRODUCTION_MIGRATIONS/);
  assert.match(md, /Rollback/i);
  assert.match(md, /do \*\*not\*\* create a new Supabase project/i);
});
