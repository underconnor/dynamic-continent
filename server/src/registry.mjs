// Operators must register a real application before creating its namespace.
export const APPS = Object.freeze({
  sift: Object.freeze({ name: 'Sift', bundle: 'kr.flyjung.Sift', team: 'W5CNT3DMCU', archivePrefix: 'Sift' }),
  'dynamic-continent': Object.freeze({ name: 'Dynamic Continent', bundle: 'kr.flyjung.DynamicContinent', team: 'W5CNT3DMCU', archivePrefix: 'Dynamic-Continent' })
});
export function registered(slug) { return Object.hasOwn(APPS, slug) ? APPS[slug] : null; }
