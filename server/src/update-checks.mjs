import { dayOffset, utcDay } from './statistics.mjs';

export const DAILY_UPDATE_CHECK_LIMIT = 20_000;
const HISTORY_DAYS = 7;
const BATCH_WINDOW_MS = 1000;
const BATCH_LIMIT = 1000;
const MIDNIGHT_GRACE_MS = 30_000;
const DAY_MS = 86_400_000;
const OK_STATUS = new Set([200, 204, 206, 304]);
const pending = new Map();
const exhaustedDay = new Map();

export function recordUpdateCheck(ctx, env, slug, method, status) {
  if (!ctx || method !== 'GET' || !OK_STATUS.has(status) || env.UPDATE_CHECKS_PAUSED === 'true') return;
  const day = utcDay(new Date());
  if (exhaustedDay.get(slug) === day) return;
  const previous = pending.get(slug);
  if (previous?.day === day) {
    previous.count = Math.min(previous.count + 1, BATCH_LIMIT);
    return;
  }
  const batch = {day, count:1};
  pending.set(slug, batch);
  ctx.waitUntil(flushBatch(env, slug, batch));
}

async function flushBatch(env, slug, batch) {
  try {
    await new Promise(resolve => setTimeout(resolve, BATCH_WINDOW_MS));
    if (pending.get(slug) === batch) pending.delete(slug);
    if (exhaustedDay.get(slug) === batch.day) return;
    const {success} = await env.UPDATE_CHECK_RATE.limit({key:'manifest-gets:'+slug});
    if (!success) return;
    const hasBudget = await env.STATS.getByName(slug).recordUpdateChecks(batch.day, batch.count);
    if (hasBudget === false && batch.day >= (exhaustedDay.get(slug) ?? '')) exhaustedDay.set(slug, batch.day);
  } catch {
    // Best-effort counts must never affect the client or replay an uncertain write.
  } finally {
    if (pending.get(slug) === batch) pending.delete(slug);
  }
}

export class UpdateCheckTotals {
  constructor(sql) {
    this.sql = sql;
    this.exhaustedDay = '';
    this.sql.exec('CREATE TABLE IF NOT EXISTS daily_update_checks (day TEXT PRIMARY KEY, requests INTEGER NOT NULL, as_of TEXT NOT NULL)');
  }

  record(day, count, now) {
    const today = utcDay(now);
    const justAfterMidnight = now.getTime() % DAY_MS < MIDNIGHT_GRACE_MS;
    if (day !== today && !(justAfterMidnight && day === dayOffset(now, -1))) return false;
    if (!Number.isInteger(count) || count < 1 || count > BATCH_LIMIT || this.exhaustedDay === day) return false;
    const [row] = this.sql.exec('SELECT requests FROM daily_update_checks WHERE day = ?', day);
    const current = row?.requests ?? 0;
    const updated = Math.min(current + count, DAILY_UPDATE_CHECK_LIMIT);
    if (updated > current) {
      if (!row) this.purge(now);
      this.sql.exec('INSERT INTO daily_update_checks VALUES (?, ?, ?) ON CONFLICT(day) DO UPDATE SET requests = excluded.requests, as_of = MAX(daily_update_checks.as_of, excluded.as_of)',
        day, updated, now.toISOString());
    }
    if (updated < DAILY_UPDATE_CHECK_LIMIT) return true;
    if (day > this.exhaustedDay) this.exhaustedDay = day;
    return false;
  }

  purge(now) {
    this.sql.exec('DELETE FROM daily_update_checks WHERE day < ?', dayOffset(now, 1 - HISTORY_DAYS));
  }

  summary(now, paused) {
    if (paused) return {status:'paused', asOf:null, daily:[]};
    const oldest = dayOffset(now, 1 - HISTORY_DAYS);
    const rows = [...this.sql.exec('SELECT day, requests, as_of FROM daily_update_checks WHERE day BETWEEN ? AND ?', oldest, utcDay(now))];
    if (!rows.length) return {status:'pending', asOf:null, daily:[]};
    const counts = new Map(rows.map(row => [row.day, row.requests]));
    const asOf = rows.map(row => row.as_of).sort().at(-1);
    const daily = Array.from({length:HISTORY_DAYS}, (_, i) => {
      const day = dayOffset(now, i + 1 - HISTORY_DAYS);
      return {day, requests:counts.get(day) ?? 0};
    });
    return {status:'available', asOf, daily};
  }
}
