// Rezervasyonlar for the Personel and Yönetici apps. Read-only projection of
// the authoritative Windows POS; every action is a command the Windows POS
// validates (status rules: packages/nohut_core/lib/reservation_rules.dart).
// No new permission ids: seeing them needs tables.view, acting needs
// orders.create (the same people who open table bills).
import { newRequestId } from './commands';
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
  r.tables.length > 1 ? `Masa ${r.tables.join(' + ')}` : r.tables.length ? `Masa ${r.tables[0]}` : 'Masa atanmadı';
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
  const today = istanbulDate(ctx.now);
  const newButton = actionButton(ctx, { label: 'Yeni Rezervasyon', op: 'orders.create', primary: true, onclick: () => reservationForm(ctx) });
  if (!all.length) return h('div', { class: 'stack' }, newButton, empty('Yakında rezervasyon yok.', 'clock'));
  const now = ctx.now.getTime();
  const todays = all.filter((r) => istanbulDate(r.start) === today);
  const seated = todays.filter((r) => r.status === 'checkedIn');
  const next = todays.filter((r) => r.status !== 'checkedIn' && active(r) && new Date(r.start).getTime() >= now - 30 * 60000);
  const rest = todays.filter((r) => !seated.includes(r) && !next.includes(r));
  const later = all.filter((r) => istanbulDate(r.start) > today && active(r));
  const days = [...new Set(later.map((r) => istanbulDate(r.start)))];
  const guests = todays.filter(active).reduce((n, r) => n + r.party, 0);
  const waiting = all.filter((r) => r.status === 'awaitingConfirmation').length;
  return h(
    'div',
    {},
    h(
      'div',
      { class: 'summary' },
      h('span', {}, h('strong', {}, String(todays.filter(active).length)), ' bugün'),
      h('span', {}, h('strong', {}, String(guests)), ' misafir'),
      waiting ? h('span', { class: 'gold-ink' }, h('strong', {}, String(waiting)), ' onay bekliyor') : null,
    ),
    newButton,
    seated.length ? section('Masada', h('div', { class: 'list' }, ...seated.map((r) => row(ctx, r)))) : null,
    next.length ? section('Bugün sıradaki', h('div', { class: 'list' }, ...next.map((r) => row(ctx, r)))) : null,
    rest.length ? section('Bugün diğer', h('div', { class: 'list' }, ...rest.map((r) => row(ctx, r)))) : null,
    ...days.map((d) => section(dayTitle(d, today), h('div', { class: 'list' }, ...later.filter((r) => istanbulDate(r.start) === d).map((r) => row(ctx, r))))),
  );
}

const cmd = (ctx: Ctx) => ({ requestId: newRequestId(), expectedRevision: ctx.snap.revision, staffId: ctx.snap.session.employeeId });
const DAY_NAMES = ['Pazar', 'Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi'];
const MONTHS = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
/** Istanbul calendar date (YYYY-MM-DD) of an instant. */
export function istanbulDate(iso: string | Date): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Istanbul', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(iso));
}
function dayTitle(date: string, today: string): string {
  const d = new Date(date + 'T12:00:00Z');
  const tomorrow = istanbulDate(new Date(new Date(today + 'T12:00:00Z').getTime() + 86400000));
  const label = `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${DAY_NAMES[d.getUTCDay()]}`;
  return date === today ? `Bugün · ${label}` : date === tomorrow ? `Yarın · ${label}` : label;
}
const preorderCents = (r: Reservation) => r.preorderCents ?? (r.preorder ?? []).reduce((n, l) => n + (l.cents ?? 0) * l.qty, 0);
const late = (r: Reservation, now: Date) => now.getTime() > new Date(r.start).getTime() + 15 * 60000;

async function act(ctx: Ctx, action: string, payload: object) {
  const result = await ctx.send('action', { ...cmd(ctx), action, ...payload });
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
          h('div', { class: 'list-row static' }, h('strong', { class: 'grow' }, 'Tahmini toplam'), h('strong', {}, money(preorderCents(r)))),
        )
      : h('p', { class: 'muted small' }, 'Ön sipariş yok.'),
    lines.length ? h('p', { class: 'muted small' }, 'Ön sipariş ödeme değildir; satış masada kapanır.') : null,
  );
  const canSeat = r.status === 'confirmed';
  const live = r.status === 'confirmed' || r.status === 'awaitingConfirmation';
  const foot = h(
    'div',
    { class: 'stack' },
    canSeat
      ? actionButton(ctx, {
          label: 'Misafir Geldi',
          op: 'orders.create',
          primary: true,
          onclick: () => (r.tables.length ? act(ctx, 'reservation.checkIn', { reservationId: r.id }) : seatSheet(ctx, r)),
        })
      : null,
    canSeat ? h('small', { class: 'muted center' }, `${r.tables.length ? `${tablesText(r)} açılır` : 'Masayı şimdi seçersiniz'}${lines.length ? ', ön sipariş adisyona eklenir' : ''}`) : null,
    h(
      'div',
      { class: 'res-actions' },
      r.phone
        ? h('a', { class: 'btn small', href: `tel:${r.phone}` }, ic('phone', 16), 'Ara')
        : r.phoneMasked
          ? h('span', { class: 'btn small static' }, ic('phone', 16), r.phoneMasked)
          : null,
      r.status === 'checkedIn' && r.orderId == null
        ? actionButton(ctx, { label: 'Sipariş Al', op: 'orders.create', onclick: () => (closeSheet(), ctx.go(`siparis?table=${r.tables[0]}`)) })
        : null,
      canSeat && late(r, ctx.now)
        ? actionButton(ctx, { label: 'Gelmedi', op: 'orders.create', onclick: () => act(ctx, 'reservation.noShow', { reservationId: r.id }) })
        : null,
    ),
    live && r.whatsappUrl
      ? h(
          'a',
          {
            class: 'btn',
            href: r.whatsappUrl,
            target: '_blank',
            rel: 'noopener',
            onclick: () => void ctx.send('action', { ...cmd(ctx), action: 'reservation.whatsappRequested', reservationId: r.id }),
          },
          ic('phone', 16),
          r.contactState === 'requested' ? 'WhatsApp Mesajını Tekrar Aç' : "WhatsApp'tan Onay İste",
        )
      : null,
    live && (r.contactState === 'requested' || r.status === 'awaitingConfirmation') && r.whatsappUrl
      ? actionButton(ctx, {
          label: 'Müşteri Onayladı',
          op: 'orders.create',
          onclick: () => {
            if (confirm('Müşterinin WhatsApp\'tan "ONAYLIYORUM" cevabını gördünüz mü?')) void act(ctx, 'reservation.whatsappConfirmed', { reservationId: r.id });
          },
        })
      : null,
    r.contactState === 'customerReplied' ? h('small', { class: 'muted center' }, "Müşteri WhatsApp'tan onayladı") : null,
    live
      ? h(
          'div',
          { class: 'res-actions' },
          actionButton(ctx, { label: 'Düzenle', op: 'orders.create', onclick: () => reservationForm(ctx, r) }),
          actionButton(ctx, { label: 'İptal Et', op: 'orders.create', onclick: () => cancelSheet(ctx, r) }),
        )
      : null,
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

/** Booked without a table: pick a free one when the guest arrives. */
function seatSheet(ctx: Ctx, r: Reservation) {
  const open = new Set(ctx.snap.staff.orders.filter((o) => o.source === 'Masa' && o.table != null).map((o) => o.table));
  openSheet(
    'Misafiri hangi masaya oturtalım?',
    h(
      'div',
      { class: 'res-actions' },
      ...[1, 2, 3, 4, 5].map((t) =>
        h('button', { type: 'button', class: 'btn', disabled: open.has(t), onclick: () => act(ctx, 'reservation.checkIn', { reservationId: r.id, table: t }) }, open.has(t) ? `Masa ${t} · dolu` : `Masa ${t}`),
      ),
    ),
  );
}

function cancelSheet(ctx: Ctx, r: Reservation) {
  const reason = h('input', { class: 'input', placeholder: 'İptal nedeni', 'aria-label': 'İptal nedeni' }) as HTMLInputElement;
  const chips = h(
    'div',
    { class: 'res-actions' },
    ...['Müşteri iptal etti', 'Ulaşılamadı', 'Restoran kapalı'].map((q) => h('button', { type: 'button', class: 'btn small', onclick: () => (reason.value = q) }, q)),
  );
  openSheet(
    `${r.ref} iptal edilsin mi?`,
    h('div', { class: 'stack' }, h('p', { class: 'muted' }, `${r.name} · ${hhmm(r.start)} · ${r.party} kişi`), chips, reason),
    actionButton(ctx, {
      label: 'İptal Et',
      op: 'orders.create',
      primary: true,
      onclick: () => (reason.value.trim() ? void act(ctx, 'reservation.cancel', { reservationId: r.id, reason: reason.value.trim() }) : reason.focus()),
    }),
  );
}

/** New staff booking (phone, WhatsApp, Instagram, walk-in) or Düzenle. */
export function reservationForm(ctx: Ctx, r?: Reservation) {
  const local = r ? new Date(r.start) : null;
  const time = local
    ? new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/Istanbul', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(local)
    : '';
  const field = (label: string, input: HTMLElement) => h('label', { class: 'field' }, h('span', {}, label), input);
  const phone = h('input', { class: 'input', type: 'tel', inputmode: 'tel', value: r?.phone ?? '', placeholder: '05xx xxx xx xx' }) as HTMLInputElement;
  const name = h('input', { class: 'input', value: r?.name ?? '', placeholder: 'Ad (soyad isteğe bağlı)' }) as HTMLInputElement;
  const date = h('input', { class: 'input', type: 'date', value: local ? istanbulDate(local) : istanbulDate(ctx.now) }) as HTMLInputElement;
  const hour = h('input', { class: 'input', type: 'time', step: 300, value: time }) as HTMLInputElement;
  const party = h('input', { class: 'input', type: 'number', min: 1, max: 200, inputmode: 'numeric', value: r?.party ?? 2 }) as HTMLInputElement;
  const source = h('select', { class: 'input' }, ...['Telefon', 'WhatsApp', 'Instagram', 'Yerinde'].map((v) => h('option', { value: v, selected: (r?.source ?? 'Telefon') === v }, v))) as HTMLSelectElement;
  const note = h('textarea', { class: 'input', maxlength: 300, placeholder: 'Not (isteğe bağlı)' }, r?.note ?? '') as HTMLTextAreaElement;
  // Instagram DMs often come without a number: the phone is optional there.
  const contact = h('input', { class: 'input', maxlength: 60, value: r?.contact ?? '', placeholder: '@kullaniciadi' }) as HTMLInputElement;
  const instaField = field('Instagram adı', contact);
  const phoneOptional = () => source.value === 'Instagram' || source.value === 'Yerinde';
  const paintSource = () => { instaField.hidden = source.value !== 'Instagram'; };
  source.addEventListener('change', paintSource);
  paintSource();
  // A few digits (0537) or part of the name: saved customers to pick from.
  const hints = h('div', { class: 'list' });
  const suggest = () => {
    let digits = phone.value.replace(/\D/g, '');
    if (digits.startsWith('90') && digits.length > 10) digits = digits.slice(2);
    if (digits.startsWith('0')) digits = digits.slice(1);
    const found =
      digits.length >= 3
        ? (ctx.snap.staff.customers ?? []).filter((c) => c.phone.replace(/\D/g, '').includes(digits)).slice(0, 4)
        : [];
    hints.replaceChildren(
      ...found.map((c) =>
        h(
          'button',
          { type: 'button', class: 'list-row', onclick: () => ((phone.value = c.phone), (name.value = c.name), hints.replaceChildren()) },
          h('span', { class: 'grow' }, h('strong', {}, c.name), h('small', {}, c.phone)),
          h('span', { class: 'tag good' }, 'Seç'),
        ),
      ),
    );
  };
  phone.addEventListener('input', suggest);
  const picked = new Set<number>(r?.tables ?? []);
  const tables = h('div', { class: 'res-actions' });
  const paintTables = () =>
    tables.replaceChildren(
      ...[1, 2, 3, 4, 5].map((t) =>
        h('button', { type: 'button', class: `btn small${picked.has(t) ? ' primary' : ''}`, 'aria-pressed': picked.has(t) ? 'true' : 'false', onclick: () => (picked.has(t) ? picked.delete(t) : picked.add(t), paintTables()) }, `Masa ${t}`),
      ),
    );
  paintTables();
  openSheet(
    r ? `Rezervasyonu Düzenle · ${r.ref}` : 'Yeni Rezervasyon',
    h(
      'div',
      { class: 'stack' },
      field('Telefon *', phone),
      hints,
      field('Misafir adı *', name),
      h('div', { class: 'res-two' }, field('Tarih *', date), field('Saat *', hour)),
      field('Kişi sayısı', party),
      h('span', { class: 'muted small' }, 'Masa(lar) · isterseniz boş bırakın, misafir gelince seçilir'),
      tables,
      r?.source === 'Website' ? null : field('Kaynak', source),
      r?.source === 'Website' ? null : instaField,
      note,
      r ? null : h('p', { class: 'muted small' }, 'Ön sipariş Windows kasada eklenebilir. Rezervasyon onaylı kaydedilir ve numaraya bağlanır.'),
    ),
    actionButton(ctx, {
      label: r ? 'Kaydet' : 'Rezervasyonu Kaydet',
      op: 'orders.create',
      primary: true,
      onclick: () => {
        const phoneOk = phone.value.replace(/\D/g, '').length >= 10 || (!phone.value.trim() && phoneOptional());
        if (!name.value.trim() || !phoneOk || !hour.value) {
          report({ state: 'rejected', message: phoneOptional() ? 'Ad ve saat gerekli.' : 'Telefon, ad ve saat gerekli.' });
          return;
        }
        void act(ctx, r ? 'reservation.edit' : 'reservation.create', {
          ...(r ? { reservationId: r.id } : {}),
          name: name.value.trim(),
          phone: phone.value.trim(),
          date: date.value,
          time: hour.value.slice(0, 5),
          party: Number(party.value) || 1,
          tables: [...picked].sort((a, b) => a - b),
          source: r?.source === 'Website' ? 'Website' : source.value,
          contact: source.value === 'Instagram' ? contact.value.trim() : '',
          note: note.value.trim(),
        });
      },
    }),
  );
}
