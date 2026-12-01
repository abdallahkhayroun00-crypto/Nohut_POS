import { describe, expect, it } from 'vitest';
import { readChannelSales, channelComparison } from '../src/shared/overview-channels';

const day = '2026-12-01';
describe('Windows-equivalent PWA channel comparison', () => {
  it('matches PR 106 synthetic values without conflating collections', () => {
    const s = readChannelSales({ day, channelSales: { day, localGrossCents: 66000,
      localOrderCount: 3, onlineGrossCents: 50000, onlineOrderCount: 1, onlineDeductionCents: 19200 } });
    expect(channelComparison(s)).toMatchObject({ gross: 116000, count: 4,
      localAverage: 22000, onlineNet: 30800, net: 96800, grossAverage: 29000, netAverage: 24200 });
  });
  it('does not double count legacy mirrors or assume missing rates', () => {
    const s = readChannelSales({ day, orders: [
      { source: 'Masa', cancelled: false, totalCents: 66000 },
      { source: 'Trendyol Go', cancelled: false, totalCents: 50000 },
    ], online: [{ source: 'Trendyol Go', totalCents: 50000 }] });
    expect(channelComparison(s)).toMatchObject({ local: 66000, localOrders: 1,
      gross: null, count: null, online: null, deduction: null, net: null });
  });
  it('rejects wrong day and invalid amounts, distinguishes explicit zero from unknown', () => {
    const s = { day, localGrossCents: 66000, localOrderCount: 3,
      onlineGrossCents: 50000, onlineOrderCount: 1, onlineDeductionCents: 0 };
    expect(channelComparison(readChannelSales({ day, channelSales: s })).net).toBe(116000);
    expect(channelComparison(readChannelSales({ day, channelSales: {...s, onlineDeductionCents: null} })).net).toBeNull();
    expect(readChannelSales({ day, channelSales: {...s, day: '2026-11-30'} })).toBeUndefined();
    expect(readChannelSales({ day, channelSales: {...s, onlineDeductionCents: 50001} })).toBeUndefined();
  });
});
