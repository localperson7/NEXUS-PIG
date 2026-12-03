import assert from 'node:assert/strict';
import test from 'node:test';
import { createCbuRatesHandler } from '../functions/cbu-rates.mjs';

test('cbu-rates rejects non-GET requests with 405', async () => {
  const handler = createCbuRatesHandler({
    fetchImpl: async () => {
      throw new Error('should not fetch');
    },
  });
  const res = await handler(new Request('https://example.test/api/cbu-rates', { method: 'POST' }));
  assert.equal(res.status, 405);
});

test('cbu-rates fetches fixed official CBU URL and returns validated USD, EUR, RUB and BYN', async () => {
  let calledUrl = null;
  const handler = createCbuRatesHandler({
    fetchImpl: async (url) => {
      calledUrl = url;
      return new Response(
        JSON.stringify([
          { Ccy: 'RUB', Nominal: '100', Rate: '13000.00', Date: '01.12.2026' },
          { Ccy: 'BYN', Nominal: '10', Rate: '39624.90', Date: '01.12.2026' },
          { Ccy: 'KZT', Nominal: '1', Rate: '23.20', Date: '01.12.2026' },
          { Ccy: 'USD', Nominal: '1', Rate: '12850.25', Date: '01.12.2026', Extra: 'ignored' },
          { Ccy: 'EUR', Nominal: '1', Rate: '13610.50', Date: '01.12.2026' },
        ]),
        { status: 200, headers: { 'content-type': 'application/json' } },
      );
    },
  });

  const res = await handler(new Request('https://example.test/api/cbu-rates?url=https://evil.test'));
  assert.equal(calledUrl, 'https://cbu.uz/en/arkhiv-kursov-valyut/json/');
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('cache-control'), 'public, max-age=300, s-maxage=300');
  const body = await res.json();
  assert.deepEqual(body, [
    { Ccy: 'USD', Nominal: '1', Rate: '12850.25', Date: '01.12.2026' },
    { Ccy: 'EUR', Nominal: '1', Rate: '13610.50', Date: '01.12.2026' },
    { Ccy: 'RUB', Nominal: '100', Rate: '13000.00', Date: '01.12.2026' },
    { Ccy: 'BYN', Nominal: '10', Rate: '39624.90', Date: '01.12.2026' },
  ]);
});

test('cbu-rates rejects malformed JSON, missing currencies, oversized payload, upstream 500, and timeout', async () => {
  const malformed = createCbuRatesHandler({
    fetchImpl: async () => new Response('{not-json', { status: 200 }),
  });
  assert.equal((await malformed(new Request('https://example.test/api/cbu-rates'))).status, 502);

  const missingEur = createCbuRatesHandler({
    fetchImpl: async () =>
      new Response(JSON.stringify([{ Ccy: 'USD', Nominal: '1', Rate: '12850', Date: '01.12.2026' }])),
  });
  assert.equal((await missingEur(new Request('https://example.test/api/cbu-rates'))).status, 502);

  const oversized = createCbuRatesHandler({
    maxBytes: 32,
    fetchImpl: async () => new Response('x'.repeat(64), { status: 200 }),
  });
  assert.equal((await oversized(new Request('https://example.test/api/cbu-rates'))).status, 502);

  const upstreamError = createCbuRatesHandler({
    fetchImpl: async () => new Response('down', { status: 503 }),
  });
  assert.equal((await upstreamError(new Request('https://example.test/api/cbu-rates'))).status, 502);

  const timeout = createCbuRatesHandler({
    fetchImpl: async () => {
      const err = new Error('timed out');
      err.name = 'TimeoutError';
      throw err;
    },
  });
  assert.equal((await timeout(new Request('https://example.test/api/cbu-rates'))).status, 504);
});
