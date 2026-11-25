import { DurableObject } from 'cloudflare:workers';
import { Counters, utcDay } from './statistics.mjs';
import { Licenses } from './licenses.mjs';
import { APPS } from './registry.mjs';
import { adminOrPublic } from './router.mjs';
import { UpdateCheckTotals } from './update-checks.mjs';

export class Statistics extends DurableObject {
  constructor(state, env) {
    super(state, env);
    this.counters = new Counters(state.storage.sql);
    this.licenses = new Licenses(state.storage.sql);
    this.updateChecks = new UpdateCheckTotals(state.storage.sql);
  }
  // These RPC methods are available only on the private Durable Object binding.
  record(day, activity, install) {
    const now = new Date();
    if (utcDay(now) !== day) return 400;
    return this.ctx.storage.transactionSync(() => this.counters.accept(now, activity, install)) ? 204 : 429;
  }
  summary() {
    const now = new Date();
    return {...this.counters.summary(now), licenses: this.licenses.recent(),
      updateChecks: this.updateChecks.summary(now, this.env.UPDATE_CHECKS_PAUSED === 'true')};
  }
  recordUpdateChecks(day, count) {
    if (this.env.UPDATE_CHECKS_PAUSED === 'true') return null;
    return this.ctx.storage.transactionSync(() => this.updateChecks.record(day, count, new Date()));
  }
  async issue(id) {
    const {key,digest} = await this.licenses.newSecret();
    const status = this.ctx.storage.transactionSync(() => this.licenses.issue(id, digest, utcDay(new Date())));
    return status === 201 ? {status, key} : {status};
  }
  validate(digest) { return this.licenses.check(digest, utcDay(new Date())); }
  revoke(id) { return this.licenses.revoke(id, utcDay(new Date())); }
  purge() {
    const now = new Date();
    this.counters.purge(now);
    this.updateChecks.purge(now);
  }
}

export default {
  async fetch(request, env, ctx) {
    try { return await adminOrPublic(request, env, APPS, ctx); }
    catch { return new Response(null, {status: 503, headers: {'Cache-Control':'no-store','Retry-After':'300'}}); }
  },
  async scheduled(_event, env, ctx) {
    ctx.waitUntil(Promise.all(Object.keys(APPS).map(slug => env.STATS.getByName(slug).purge())));
  }
};
