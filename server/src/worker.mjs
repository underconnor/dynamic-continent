import { DurableObject } from 'cloudflare:workers';
import { Counters, utcDay } from './statistics.mjs';
import { Licenses } from './licenses.mjs';
import { APPS } from './registry.mjs';
import { adminOrPublic } from './router.mjs';

export class Statistics extends DurableObject {
  constructor(state, env) {
    super(state, env);
    this.counters = new Counters(state.storage.sql);
    this.licenses = new Licenses(state.storage.sql);
  }
  // These RPC methods are available only on the private Durable Object binding.
  record(day, activity, install) {
    const now = new Date();
    if (utcDay(now) !== day) return 400;
    return this.ctx.storage.transactionSync(() => this.counters.accept(now, activity, install)) ? 204 : 429;
  }
  summary() {
    return {...this.counters.summary(new Date()), licenses: this.licenses.recent()};
  }
  async issue(id) {
    const {key,digest} = await this.licenses.newSecret();
    const status = this.ctx.storage.transactionSync(() => this.licenses.issue(id, digest, utcDay(new Date())));
    return status === 201 ? {status, key} : {status};
  }
  validate(digest) { return this.licenses.check(digest, utcDay(new Date())); }
  revoke(id) { return this.licenses.revoke(id, utcDay(new Date())); }
  purge() { this.counters.purge(new Date()); }
}

export default {
  async fetch(request, env) {
    try { return await adminOrPublic(request, env); }
    catch { return new Response(null, {status: 503, headers: {'Cache-Control':'no-store','Retry-After':'300'}}); }
  },
  async scheduled(event, env, ctx) {
    ctx.waitUntil(Promise.all(Object.keys(APPS).map(slug => env.STATS.getByName(slug).purge())));
  }
};
