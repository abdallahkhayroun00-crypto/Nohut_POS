// Where the app's data comes from.
//  - Production: the authenticated cloud projection (Phase 2 PR-05B + Phase 3
//    login). Until both exist the app shows the sign-in gate, never data.
//  - `vite --mode fixtures`: clearly labelled synthetic data for development
//    and screenshots. That branch is removed from production bundles
//    (import.meta.env.MODE is a build-time constant) and CI checks it.
import type { CloudState } from './cloud';
import { probe, readConfig } from './cloud';
import { type CommandChannel, offlineChannel } from './commands';
import { ReadRefused, type ReadSession, readSnapshot } from './cloud-read';
import type { Snapshot } from './model';

export type LoadState =
  | { kind: 'ready'; snapshot: Snapshot; fixtures: boolean }
  | { kind: 'signedOut'; cloud: CloudState }
  /** Signed in, but the cloud read projection is not available yet (honest state, never invented data). */
  | { kind: 'awaitingData'; cloud: CloudState };

export interface DataSource {
  load(session?: ReadSession | null): Promise<LoadState>;
  commands: CommandChannel;
}

export function cloudSource(env: Record<string, string | undefined>): DataSource {
  return {
    commands: offlineChannel,
    async load(session = null) {
      const config = readConfig(env);
      const cloud = await probe(config);
      if (!session) return { kind: 'signedOut', cloud };
      if (!config) return { kind: 'awaitingData', cloud };
      try {
        return { kind: 'ready', snapshot: await readSnapshot(config, session), fixtures: false };
      } catch (e) {
        if (e instanceof ReadRefused && e.code === 'auth_required') return { kind: 'signedOut', cloud };
        return { kind: 'awaitingData', cloud };
      }
    },
  };
}

export async function createSource(app: 'personel' | 'yonetici'): Promise<DataSource> {
  if (import.meta.env.MODE === 'fixtures') {
    const { fixtureSource } = await import('../fixtures/source');
    return fixtureSource(app);
  }
  return cloudSource(import.meta.env as Record<string, string | undefined>);
}
