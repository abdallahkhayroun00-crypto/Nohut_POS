-- Mesai: staff may save today's shift with only a start time (open record).
-- The cloud check required every manual shift to have an end, so sync of an
-- open manual shift was refused (sync stopped, rpc_refused). Additive
-- relaxation: an open manual shift is allowed; once it has an end the old
-- span/break rule still applies. "multiple open shifts" guard is unchanged.
alter table nohut_private.shifts drop constraint manual_shift_span;
alter table nohut_private.shifts add constraint manual_shift_span check (
  source <> 'manual' or ended_at is null or (
    ended_at > started_at and
    break_minutes::numeric < extract(epoch from (ended_at - started_at)) / 60::numeric));
