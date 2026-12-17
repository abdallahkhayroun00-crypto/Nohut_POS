// Rezervasyonlar for the Personel and Yönetici apps. Read-only projection of
// the authoritative Windows POS; every action is a command the Windows POS
// validates (status rules: packages/nohut_core/lib/reservation_rules.dart).
// No new permission ids: seeing them needs tables.view, acting needs
// orders.create (the same people who open table bills).
import { hhmm, money } from './format';
import type { Order, Reservation, ReservationStatus } from './model';
import { type Ctx, actionButton, closeSheet, empty, h, ic, openSheet, report, section } from './ui';

export const statusText: Record<ReservationStatus, string> = {
  requested: 'Talep Alındı',
  pendingAuthority: 'İşlem Bekliyor',
  awaitingConfirmation: 'Onay Bekliyor',
  confirmed: 'Onaylandı',
  checkedIn: 'Misafir Geldi',
  completed: 'Tamamlandı',
  cancelled: 'İptal Edildi',
  expired: 'Onay Süresi Doldu',
  noShow: 'Gelmedi',
  rejected: 'Reddedildi',
};
const tone: Partial<Record<ReservationStatus, string>> = {
  awaitingConfirmation: 'gold',
  pendingAuthority: 'gold',
  requested: 'gold',
  confirmed: 'good',
  checkedIn: 'arrived',
  cancelled: 'bad',
  expired: 'bad',
  noShow: 'bad',
};

const tablesText = (r: Reservation) =>
  r.tables.length > 1 ? `Masa ${r.tables.join(' + ')}` : `Masa ${r.tables[0] ?? '—'}`;
const active = (r: Reservation) => ['confirmed', 'checkedIn', 'awaitingConfirmation', 'pendingAuthority', 'requested'].includes(r.status);

export function todaysReservations(ctx: Ctx): Reservation[] {
  return [...(ctx.snap.staff.reservations ?? [])].sort((a, b) => a.start.localeCompare(b.start));
}

/** Next upcoming confirmed reservation for a table within 90 minutes. */
export function upcomingFor(ctx: Ctx, table: number): Reservation | undefined {
  const now = ctx.now.getTime();
  return todaysReservations(ctx).find((r) => {
    const t = new Date(r.start).getTime();
    return r.tables.includes(table) && r.status === 'confirmed' && t > now - 30 * 60000 && t < now + 90 * 60000;
  });
}

function row(ctx: Ctx, r: Reservation): HTMLElement {
  return h(
    'button',
    { type: 'button', class: `list-row res-row${active(r) ? '' : ' faded'}`, onclick: () => openReservation(ctx, r) },
    h('span', { class: 'res-time' }, hhmm(r.start)),
    h(
      'span',
      { class: 'grow' },
      h('strong', {}, `${r.name} · ${r.party} kişi`),
      h('small', {}, [tablesText(r), r.preorder?.length ? `ön sipariş ${r.preorder.reduce((n, l) => n + l.qty, 0)} ürün` : '', r.contact ?? ''].filter(Boolean).join(' · ')),
    ),
    h('span', { class: `tag ${tone[r.status] ?? ''}` }, statusText[r.status]),
  );
}

export function reservationsScreen(ctx: Ctx): HTMLElement {
  const all = todaysReservations(ctx);
  if (!all.length) return empty('Bugün rezervasyon yok.', 'clock');
  const now = ctx.now.getTime();
  const seated = all.filter((r) => r.status === 'checkedIn');
  const next = all.filter((r) => r.status !== 'checkedIn' && active(r) && new Date(r.start).getTime() >= now - 30 * 60000);
  const rest = all.filter((r) => !seated.includes(r) && !next.includes(r));
  const guests = all.filter(active).reduce((n, r) => n + r.party, 0);
  const waiting = all.filter((r) => r.status === 'awaitingConfirmation').length;
  return h(
    'div',
    {},
    h(
      'div',
      { class: 'summary' },
      h('span', {}, h('strong', {}, String(all.filter(active).length)), ' rezervasyon'),
      h('span', {}, h('strong', {}, String(guests)), ' misafir'),
      waiting ? h('span', { class: 'gold-ink' }, h('strong', {}, String(waiting)), ' onay bekliyor') : null,
    ),
    seated.length ? section('Masada', h('div', { class: 'list' }, ...seated.map((r) => row(ctx, r)))) : null,
    next.length ? section('Sıradaki', h('div', { class: 'list' }, ...next.map((r) => row(ctx, r)))) : null,
    rest.length ? section('Diğer', h('div', { class: 'list' }, ...rest.map((r) => row(ctx, r)))) : null,
  );
}

async function act(ctx: Ctx, action: string, payload: object) {
  const result = await ctx.send('action', { action, ...payload });
  report(result);
  closeSheet();
  ctx.rerender();
}

export function openReservation(ctx: Ctx, r: Reservation) {
  const lines = r.preorder ?? [];
  const body = h(
    'div',
    { class: 'stack' },
    h('p', { class: 'muted' }, `${hhmm(r.start)} · ${tablesText(r)} · ${r.ref}`, r.note ? ` · ${r.note}` : ''),
    h('span', { class: `tag ${tone[r.status] ?? ''}` }, statusText[r.status]),
    lines.length
      ? h(
          'div',
          { class: 'list' },
          ...lines.map((l) => h('div', { class: 'list-row static' }, h('span', { class: 'grow' }, `${l.qty}× ${l.name}`))),
          h('div', { class: 'list-row static' }, h('strong', { class: 'grow' }, 'Tahmini toplam'), h('strong', {}, money(r.preorderCents ?? 0))),
        )
      : h('p', { class: 'muted small' }, 'Ön sipariş yok.'),
    lines.length ? h('p', { class: 'muted small' }, 'Ön sipariş ödeme değildir; satış masada kapanır.') : null,
  );
  const canSeat = r.status === 'confirmed';
  const foot = h(
    'div',
    { class: 'stack' },
    canSeat
      ? actionButton(ctx, {
          label: 'Misafir Geldi',
          op: 'orders.create',
          primary: true,
          onclick: () => act(ctx, 'reservation.checkIn', { reservationId: r.id }),
        })
      : null,
    canSeat ? h('small', { class: 'muted center' }, `${tablesText(r)} açılır${lines.length ? ', ön sipariş adisyona eklenir' : ''}`) : null,
    h(
      'div',
      { class: 'res-actions' },
      r.phoneMasked ? h('span', { class: 'btn small static' }, ic('phone', 16), r.phoneMasked) : null,
      r.status === 'checkedIn' && r.orderId == null
        ? actionButton(ctx, { label: 'Sipariş Al', op: 'orders.create', onclick: () => (closeSheet(), ctx.go(`siparis?table=${r.tables[0]}`)) })
        : null,
      canSeat ? actionButton(ctx, { label: 'Gelmedi', op: 'orders.create', onclick: () => act(ctx, 'reservation.noShow', { reservationId: r.id }) }) : null,
    ),
  );
  openSheet(`${r.name} · ${r.party} kişi`, body, foot);
}

/** `Rezervasyona Bağla` on an open table bill. */
export function linkReservationSheet(ctx: Ctx, order: Order) {
  const options = todaysReservations(ctx).filter((r) => (r.status === 'confirmed' || r.status === 'checkedIn') && r.orderId == null);
  let chosen = options.find((r) => r.tables.includes(order.table ?? -1))?.id ?? options[0]?.id;
  const list = h('div', { class: 'list' });
  const paint = () => {
    list.replaceChildren(
      ...options.map((r) =>
        h(
          'button',
          { type: 'button', class: `list-row res-pick${r.id === chosen ? ' on' : ''}`, 'aria-pressed': r.id === chosen ? 'true' : 'false', onclick: () => ((chosen = r.id), paint()) },
          h('span', { class: 'radio', 'aria-hidden': 'true' }),
          h('span', { class: 'grow' }, h('strong', {}, `${hhmm(r.start)} · ${r.name} · ${r.party} kişi`), h('small', {}, `${r.ref} · ${tablesText(r)}${r.tables.includes(order.table ?? -1) ? '' : ' (başka masa)'}${r.preorder?.length ? ' · ön sipariş var' : ''}`)),
          h('span', { class: `tag ${tone[r.status] ?? ''}` }, statusText[r.status]),
        ),
      ),
    );
  };
  paint();
  openSheet(
    'Rezervasyona bağla',
    options.length
      ? h('div', { class: 'stack' }, h('p', { class: 'muted' }, `Masa ${order.table} · bugün`), list, h('p', { class: 'note-box' }, 'Bağlanınca misafir geldi sayılır ve ön siparişteki ürünler bu adisyona eklenir. Mevcut ürünler korunur.'))
      : empty('Bağlanabilecek rezervasyon yok.', 'clock'),
    options.length
      ? actionButton(ctx, {
          label: 'Bağla ve ön siparişi ekle',
          op: 'orders.create',
          primary: true,
          onclick: () => chosen && act(ctx, 'reservation.linkOrder', { reservationId: chosen, orderId: order.id }),
        })
      : undefined,
  );
}
