// A register holds the largest observed run of zero bits for one hash bucket.
// Use small-range correction for installations with only a few observations.
export const REGISTER_COUNT = 2048;
export const RETENTION_DAYS = 90;
export const DAILY_REQUEST_LIMIT = 100000;
export const utcDay = date => date.toISOString().slice(0, 10);
export const dayOffset = (date, offset) => utcDay(new Date(date.getTime() + offset * 86400000));

export function registerFor(hash) {
  const bucket = (hash[0] << 3) | (hash[1] >>> 5);
  let rank = 1;
  for (let bit = 11; bit < 64; bit++) {
    if (hash[bit >>> 3] & (0x80 >>> (bit % 8))) break;
    rank++;
  }
  return { bucket, rank };
}

export function estimate(registers) {
  if (!registers) return 0;
  let empty = 0, inverse = 0;
  for (const rank of registers) {
    inverse += 2 ** -rank;
    if (rank === 0) empty++;
  }
  const count = REGISTER_COUNT;
  let estimate = (0.7213 / (1 + 1.079 / count)) * count * count / inverse;
  if (empty && estimate <= count * 2.5) estimate = count * Math.log(count / empty);
  return Math.round(estimate);
}

export class Counters {
  constructor(sql) {
    this.sql = sql;
    sql.exec('CREATE TABLE IF NOT EXISTS sketches (day TEXT PRIMARY KEY, registers BLOB NOT NULL, requests INTEGER NOT NULL CHECK(requests >= 0))');
  }

  purge(now) {
    this.sql.exec("DELETE FROM sketches WHERE day != '*' AND day < ?", dayOffset(now, 1 - RETENTION_DAYS));
  }

  read(key) {
    return [...this.sql.exec('SELECT registers, requests FROM sketches WHERE day = ?', key)][0];
  }

  write(key, registers, requests) {
    this.sql.exec('INSERT INTO sketches VALUES (?, ?, ?) ON CONFLICT(day) DO UPDATE SET registers = excluded.registers, requests = excluded.requests',
      key, registers.buffer, requests);
  }

  // Called inside one storage.transactionSync with no intervening network I/O.
  accept(now, activity, install) {
    const today = utcDay(now);
    const daily = this.read(today);
    if (!daily) this.purge(now);
    const requests = daily?.requests ?? 0;
    if (requests >= DAILY_REQUEST_LIMIT) return false;
    const active = daily ? new Uint8Array(daily.registers) : new Uint8Array(REGISTER_COUNT);
    active[activity.bucket] = Math.max(active[activity.bucket], activity.rank);
    this.write(today, active, requests + 1);
    if (install) {
      const all = this.read('*');
      const total = all ? new Uint8Array(all.registers) : new Uint8Array(REGISTER_COUNT);
      if (install.rank > total[install.bucket]) {
        total[install.bucket] = install.rank;
        this.write('*', total, 0);
      }
    }
    return true;
  }

  summary(now) {
    this.purge(now);
    const results = new Map();
    for (const row of this.sql.exec('SELECT day, registers FROM sketches')) {
      results.set(row.day, estimate(new Uint8Array(row.registers)));
    }
    const daily = Array.from({ length: RETENTION_DAYS }, (_, i) => {
      const day = dayOffset(now, 1 - RETENTION_DAYS + i);
      return { day, active: results.get(day) ?? 0 };
    });
    return { asOf: utcDay(now), installations: results.get('*') ?? 0, daily };
  }
}
