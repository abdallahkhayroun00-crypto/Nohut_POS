import { hhmm, shortDay } from './format';
import { type Ctx, empty, h, ic } from './ui';

export function notificationScreen(ctx: Ctx) {
  const feed = ctx.snap.notifications;
  if (!feed) return empty('Bildirimler şu anda alınamıyor.', 'bell');
  return h('div', {},
    h('p', { class: 'muted' }, feed.stale ? 'Son eşitlenen bildirimler · güncellik doğrulanmadı.' : 'Bulut bildirimleri'),
    h('p', {}, `${feed.unreadCount} okunmamış · Son ${feed.items.length} bildirim`),
    ...(feed.items.length ? [h('div', { class: 'list' }, ...feed.items.map(x =>
      h('div', { class: 'list-row static' },
        ic('bell', 18),
        h('div', { class: 'grow' }, h('strong', {}, x.title), h('p', {}, x.body),
          h('small', {}, `${shortDay(new Date(Date.parse(x.createdAt) + 3 * 3600000).toISOString().slice(0, 10))} · ${hhmm(x.createdAt)}`)),
        h('span', { class: `tag ${x.read ? '' : 'warn'}` }, x.read ? 'Okundu' : 'Yeni'))))] :
      [empty('Bildirim yok.', 'bell')]));
}
