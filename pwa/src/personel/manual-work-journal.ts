// Persist only an opaque pending request ID; no access token, payload, wage or note.
// One pending manual operation across Mesai/Vardiya and tabs for an authenticated
// actor/device/project. Do not scope by permission version: a changed grant
// must never silently discard an uncertain operation.
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export interface ManualJournal {
  read(): Promise<string | null>;
  claim(id: string): Promise<{ id: string; created: boolean }>;
  clear(id: string): Promise<void>;
}
type Lock = <T>(name: string, fn: () => T) => Promise<T>;
export function manualJournal(scope: { project: string; actorId: string; deviceId: string },
  storage: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>,
  lock: Lock): ManualJournal {
  if (!/^[a-z0-9-]+$/.test(scope.project) || !uuid.test(scope.actorId) || !uuid.test(scope.deviceId))
    throw new Error('Kayıt kapsamı geçersiz');
  const key = ['nohut.manual.pending.v1', scope.project, scope.actorId.toLowerCase(), scope.deviceId.toLowerCase()].join('.');
  const read = () => {
    const id = storage.getItem(key);
    if (id !== null && !uuid.test(id)) throw new Error('Bekleyen kayıt doğrulanamadı');
    return id;
  };
  return {
    read: () => lock(key, read),
    claim: id => lock(key, () => {
      if (!uuid.test(id)) throw new Error('İstek kimliği geçersiz');
      const previous = read();
      if (previous !== null) return { id: previous, created: false };
      storage.setItem(key, id);
      if (read() !== id) throw new Error('Kayıt kimliği saklanamadı');
      return { id, created: true };
    }),
    clear: id => lock(key, () => {
      if (read() === id) storage.removeItem(key);
    }),
  };
}
/** Caller must supply a verified immutable actor UUID. No fallback to an
 * unlocked localStorage write: browsers without durable storage/locks fail closed. */
export function browserManualJournal(scope: Parameters<typeof manualJournal>[0]): ManualJournal {
  if (!navigator.locks) throw new Error('Güvenli kayıt desteği yok');
  return manualJournal(scope, localStorage, (name, fn) => navigator.locks.request(name, fn));
}
