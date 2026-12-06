// Read-only, strictly scoped Windows-computed month projection. Never infer
// zero from a missing amount or absent projection; do not expose extra fields.
import type { MonthView } from './model';

type Row = Record<string, unknown>;
const obj = (v: unknown): Row => {
  if (!v || typeof v !== 'object' || Array.isArray(v)) throw new Error('finance shape');
  return v as Row;
};
const int = (v: unknown): number => {
  if (typeof v !== 'number' || !Number.isSafeInteger(v)) throw new Error('finance integer');
  return v;
};
const text = (v: unknown): string => {
  if (typeof v !== 'string') throw new Error('finance text');
  return v;
};
const flag = (v: unknown): boolean => {
  if (typeof v !== 'boolean') throw new Error('finance boolean');
  return v;
};
const optionalText = (v: unknown) => v == null ? undefined : text(v);
const optionalFlag = (v: unknown) => v == null ? undefined : flag(v);
const nullableInt = (v: unknown) => v === null ? null : int(v);
function list<T>(v: unknown, project: (r: Row) => T): T[] {
  if (!Array.isArray(v)) throw new Error('finance list');
  return v.map(x => project(obj(x)));
}
export function istanbulMonth(now: Date): string {
  return new Date(now.getTime() + 3 * 3600 * 1000).toISOString().slice(0, 7);
}
export function toFinanceMonth(raw: unknown, month: string): MonthView | undefined {
  try {
    const v = obj(raw);
    if (v.month !== month) return undefined;
    const s = obj(v.summary);
    return {
      month,
      summary: {
        localReceiptsCents: int(s.localReceiptsCents), onlineKnownNetCents: int(s.onlineKnownNetCents),
        onlineUnpricedGrossCents: int(s.onlineUnpricedGrossCents), materialsCents: int(s.materialsCents),
        payrollCents: int(s.payrollCents), fixedCents: int(s.fixedCents), otherCents: int(s.otherCents),
        totalExpensesCents: int(s.totalExpensesCents), estimateCents: int(s.estimateCents),
      },
      platforms: list(v.platforms, r => ({
        source: text(r.source), grossCents: nullableInt(r.grossCents),
        deductionCents: nullableInt(r.deductionCents), netCents: nullableInt(r.netCents),
        automaticOrders: int(r.automaticOrders),
      })),
      materials: list(v.materials, r => ({
        id: int(r.id), date: text(r.date), title: text(r.title), market: optionalText(r.market),
        totalCents: int(r.totalCents), paymentMethod: optionalText(r.paymentMethod), voided: optionalFlag(r.voided),
      })),
      weeklyPayroll: list(v.weeklyPayroll, r => ({
        id: int(r.id), employeeId: int(r.employeeId), employeeName: text(r.employeeName),
        weekStart: text(r.weekStart), weekEnd: text(r.weekEnd), payType: text(r.payType),
        rateCents: int(r.rateCents), workedMinutes: int(r.workedMinutes), bonusCents: int(r.bonusCents),
        advanceCents: int(r.advanceCents), grossCents: int(r.grossCents), payableCents: int(r.payableCents),
        paid: flag(r.paid),
      })),
      monthlyFixed: list(v.monthlyFixed, r => ({
        id: int(r.id), category: text(r.category), name: text(r.name),
        dueDay: r.dueDay == null ? undefined : int(r.dueDay), amountCents: int(r.amountCents),
      })),
      fixedPayments: list(v.fixedPayments, r => ({
        templateId: int(r.templateId), month: text(r.month), paidAt: text(r.paidAt), amountCents: int(r.amountCents),
      })),
      other: list(v.other, r => ({
        id: int(r.id), date: text(r.date), category: text(r.category), name: text(r.name),
        amountCents: int(r.amountCents), voided: optionalFlag(r.voided),
      })),
    };
  } catch {
    return undefined;
  }
}
