import type { ChannelSales } from './model';

const cents = (v: unknown): v is number => typeof v === 'number' && Number.isSafeInteger(v) && v >= 0;

/** Accept only a complete, validated same-day authoritative channel summary.
 * Legacy overview includes platform mirrors and non-delivered records; those
 * cannot establish Windows-equivalent platform gross or deductions. */
export function readChannelSales(raw: any): ChannelSales | undefined {
  const s = raw?.channelSales;
  if (s && s.day === raw.day && cents(s.localGrossCents) && cents(s.localOrderCount) &&
      cents(s.onlineGrossCents) && cents(s.onlineOrderCount) &&
      (s.onlineDeductionCents === null || (cents(s.onlineDeductionCents) && s.onlineDeductionCents <= s.onlineGrossCents)) &&
      (s.localOrderCount > 0 || s.localGrossCents === 0) &&
      (s.onlineOrderCount > 0 || s.onlineGrossCents === 0) &&
      Number.isSafeInteger(s.localGrossCents + s.onlineGrossCents) &&
      Number.isSafeInteger(s.localOrderCount + s.onlineOrderCount)) {
    return { localGrossCents: s.localGrossCents, localOrderCount: s.localOrderCount,
      onlineGrossCents: s.onlineGrossCents, onlineOrderCount: s.onlineOrderCount,
      onlineDeductionCents: s.onlineGrossCents === 0 ? 0 : s.onlineDeductionCents };
  }
  if (!Array.isArray(raw?.orders)) return undefined;
  const local = raw.orders.filter((x: any) => x?.source === 'Masa' || x?.source === 'Gel-Al');
  if (!local.every((x: any) => typeof x.cancelled === 'boolean' && cents(x.totalCents))) return undefined;
  const eligible = local.filter((x: any) => !x.cancelled);
  const total = eligible.reduce((n: number, x: any) => n + x.totalCents, 0);
  if (!cents(total)) return undefined;
  return { localGrossCents: total, localOrderCount: eligible.length,
    onlineGrossCents: null, onlineOrderCount: null, onlineDeductionCents: null };
}

export function channelComparison(s: ChannelSales | undefined) {
  const local = s?.localGrossCents ?? null, localOrders = s?.localOrderCount ?? null;
  const online = s?.onlineGrossCents ?? null, onlineOrders = s?.onlineOrderCount ?? null;
  const deduction = s?.onlineDeductionCents ?? null;
  const gross = local === null || online === null ? null : local + online;
  const count = localOrders === null || onlineOrders === null ? null : localOrders + onlineOrders;
  const onlineNet = online === null || deduction === null ? null : online - deduction;
  const net = local === null || onlineNet === null ? null : local + onlineNet;
  const average = (amount: number | null, n: number | null) =>
    amount === null || n === null ? null : n === 0 ? 0 : Math.round(amount / n);
  return { local, localOrders, online, onlineOrders, deduction, gross, count, onlineNet, net,
    localAverage: average(local, localOrders), grossAverage: average(gross, count), netAverage: average(net, count) };
}
