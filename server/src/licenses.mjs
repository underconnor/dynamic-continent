export const LICENSE_LIMIT = 10000;
export const DAILY_VALIDATION_LIMIT = 50000;
const RESERVATION_SIZE = 64;
export const KEY_FORMAT = /^dcl_[A-Za-z0-9_-]{43}$/;
export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const encode = new TextEncoder();

function randomKey() {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return 'dcl_' + btoa(String.fromCharCode(...bytes)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
}

export async function keyDigest(key) {
  const result = await crypto.subtle.digest('SHA-256', encode.encode(key));
  return Array.from(new Uint8Array(result), b => b.toString(16).padStart(2, '0')).join('');
}

export class Licenses {
  constructor(sql, validationLimit = DAILY_VALIDATION_LIMIT) {
    this.sql = sql;
    this.validationLimit = validationLimit;
    this.budgetDay = null;
    this.available = 0;
    this.exhausted = false;
    sql.exec('CREATE TABLE IF NOT EXISTS validation_budget (slot INTEGER PRIMARY KEY CHECK(slot = 1), day TEXT NOT NULL, reserved INTEGER NOT NULL)');
    sql.exec('CREATE TABLE IF NOT EXISTS licenses (id TEXT PRIMARY KEY, digest TEXT UNIQUE NOT NULL, issued TEXT NOT NULL, revoked TEXT)');
  }

  async newSecret() {
    const key = randomKey();
    return { key, digest: await keyDigest(key) };
  }

  // The caller commits after the asynchronous digest; no await inside this operation.
  issue(requestId, digest, today) {
    if (this.get(requestId)) return 409;
    if ([...this.sql.exec('SELECT COUNT(*) AS n FROM licenses')][0].n >= LICENSE_LIMIT) return 429;
    this.sql.exec('INSERT INTO licenses(id,digest,issued) VALUES(?,?,?)', requestId, digest, today);
    return 201;
  }

  get(id) {
    return [...this.sql.exec('SELECT id,issued,revoked FROM licenses WHERE id=?', id)][0];
  }

  // Each synchronous DO call reserves slots in one durable SQL statement.
  // Losing unused slots on eviction is conservative and cannot exceed the limit.
  check(digest, day) {
    if (this.budgetDay !== day) {
      this.budgetDay = day;
      this.available = 0;
      this.exhausted = false;
    }
    if (this.exhausted) return null;
    if (this.available === 0) {
      const previous = [...this.sql.exec('SELECT day,reserved FROM validation_budget WHERE slot=1')][0];
      const reserved = previous?.day === day ? previous.reserved : 0;
      if (previous?.day > day || reserved >= this.validationLimit) {
        this.exhausted = true;
        return null;
      }
      const lease = Math.min(RESERVATION_SIZE, this.validationLimit - reserved);
      this.sql.exec('INSERT INTO validation_budget VALUES(1,?,?) ON CONFLICT(slot) DO UPDATE SET day=excluded.day,reserved=excluded.reserved',day,reserved+lease);
      this.available = lease;
    }
    this.available--;
    return this.valid(digest);
  }

  valid(digest) {
    return [...this.sql.exec('SELECT 1 FROM licenses WHERE digest=? AND revoked IS NULL', digest)].length === 1;
  }

  revoke(id, today) {
    if (!this.get(id)) return false;
    this.sql.exec('UPDATE licenses SET revoked=? WHERE id=? AND revoked IS NULL', today, id);
    return true;
  }

  recent() {
    return [...this.sql.exec('SELECT id,issued,revoked FROM licenses ORDER BY rowid DESC LIMIT 20')];
  }
}
