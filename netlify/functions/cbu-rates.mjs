const CBU_OFFICIAL_URL = 'https://cbu.uz/en/arkhiv-kursov-valyut/json/';
const MAX_RESPONSE_BYTES = 1024 * 1024;
const REQUEST_TIMEOUT_MS = 8000;
const QUOTED_CURRENCIES = ['USD', 'EUR', 'RUB', 'BYN'];

const JSON_HEADERS = {
  'content-type': 'application/json; charset=utf-8',
  'x-content-type-options': 'nosniff',
};

function jsonError(status, message) {
  return new Response(JSON.stringify({ error: message }), {
    status,
    headers: {
      ...JSON_HEADERS,
      'cache-control': 'no-store',
    },
  });
}

function validateCurrencyEntry(entry, expectedCcy) {
  if (!entry || typeof entry !== 'object') {
    throw new Error(`Invalid ${expectedCcy} entry object.`);
  }
  const ccy = String(entry.Ccy ?? '').trim().toUpperCase();
  const nominal = String(entry.Nominal ?? '').trim();
  const rate = String(entry.Rate ?? '').trim();
  const date = String(entry.Date ?? '').trim();

  if (ccy !== expectedCcy) {
    throw new Error(`Unexpected currency code for ${expectedCcy}.`);
  }
  if (!/^\d{1,10}$/.test(nominal) || BigInt(nominal) < 1n || BigInt(nominal) > 0xffffffffn) {
    throw new Error(`Invalid nominal for ${expectedCcy}.`);
  }
  if (!/^\d+(\.\d{1,12})?$/.test(rate) || !/[1-9]/.test(rate)) {
    throw new Error(`Invalid rate for ${expectedCcy}.`);
  }
  if (!/^\d{2}\.\d{2}\.\d{4}$/.test(date)) {
    throw new Error(`Invalid date for ${expectedCcy}.`);
  }
  const [day, month, year] = date.split('.').map(Number);
  const utc = new Date(Date.UTC(year, month - 1, day));
  if (year < 2000 || utc.getUTCFullYear() !== year ||
      utc.getUTCMonth() + 1 !== month || utc.getUTCDate() !== day) {
    throw new Error(`Invalid date for ${expectedCcy}.`);
  }
  return {
    Ccy: ccy,
    Nominal: nominal,
    Rate: rate,
    Date: date,
  };
}

async function readLimitedText(response, maxBytes) {
  const contentLengthHeader = response.headers?.get?.('content-length');
  if (contentLengthHeader) {
    const declared = Number(contentLengthHeader);
    if (Number.isFinite(declared) && declared > maxBytes) {
      throw new Error('RESPONSE_TOO_LARGE');
    }
  }

  if (!response.body || typeof response.body.getReader !== 'function') {
    const text = await response.text();
    const bytes = new TextEncoder().encode(text).byteLength;
    if (bytes > maxBytes) {
      throw new Error('RESPONSE_TOO_LARGE');
    }
    return text;
  }

  const reader = response.body.getReader();
  const chunks = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > maxBytes) {
      await reader.cancel().catch(() => {});
      throw new Error('RESPONSE_TOO_LARGE');
    }
    chunks.push(value);
  }

  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(merged);
}

export function createCbuRatesHandler({
  fetchImpl = globalThis.fetch,
  maxBytes = MAX_RESPONSE_BYTES,
  timeoutMs = REQUEST_TIMEOUT_MS,
} = {}) {
  return async (req) => {
    if (req.method !== 'GET') {
      return jsonError(405, 'Method not allowed. Only GET is supported.');
    }

    let upstream;
    try {
      upstream = await fetchImpl(CBU_OFFICIAL_URL, {
        method: 'GET',
        headers: { accept: 'application/json' },
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (err) {
      const isTimeout =
        err && (err.name === 'TimeoutError' || err.name === 'AbortError');
      return jsonError(
        isTimeout ? 504 : 502,
        isTimeout
          ? 'Upstream CBU Uzbekistan request timed out.'
          : 'Failed to reach upstream CBU Uzbekistan service.',
      );
    }

    if (!upstream.ok) {
      return jsonError(
        502,
        `Upstream CBU Uzbekistan returned HTTP ${upstream.status}.`,
      );
    }

    let rawText;
    try {
      rawText = await readLimitedText(upstream, maxBytes);
    } catch (err) {
      if (err && err.message === 'RESPONSE_TOO_LARGE') {
        return jsonError(502, 'Upstream CBU response exceeded size limit.');
      }
      return jsonError(502, 'Failed to read upstream CBU response.');
    }

    let parsed;
    try {
      parsed = JSON.parse(rawText);
    } catch {
      return jsonError(502, 'Upstream CBU response was not valid JSON.');
    }

    if (!Array.isArray(parsed)) {
      return jsonError(502, 'Upstream CBU response must be a JSON array.');
    }

    const quotes = new Map();
    try {
      for (const item of parsed) {
        if (!item || typeof item !== 'object') continue;
        const ccy = String(item.Ccy ?? '').trim().toUpperCase();
        if (!QUOTED_CURRENCIES.includes(ccy)) continue;
        if (quotes.has(ccy)) throw new Error(`Duplicate quote for ${ccy}.`);
        quotes.set(ccy, validateCurrencyEntry(item, ccy));
      }
    } catch (err) {
      return jsonError(502, err.message);
    }

    if (!quotes.has('USD') || !quotes.has('EUR')) {
      return jsonError(502, 'Upstream CBU response missing USD or EUR rates.');
    }

    const body = QUOTED_CURRENCIES.filter(code => quotes.has(code)).map(code => quotes.get(code));
    return new Response(JSON.stringify(body), {
      status: 200,
      headers: {
        ...JSON_HEADERS,
        'cache-control': 'public, max-age=300, s-maxage=300',
      },
    });
  };
}

export default createCbuRatesHandler();

export const config = {
  path: '/api/cbu-rates',
};
