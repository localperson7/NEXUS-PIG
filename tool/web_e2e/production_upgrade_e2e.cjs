// NODE_PATH must resolve playwright. Pass the Stage 09 mirror, its Netlify
// deployment file manifest, and the candidate Flutter build/web directory.
'use strict';

const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const fs = require('node:fs/promises');
const http = require('node:http');
const path = require('node:path');
const { chromium } = require('playwright');

const [production, manifestPath, candidate] = process.argv.slice(2);
const storageKey = 'nexus_pig_store_v1';
const dbName = 'nexus_pig_db';
const testGoal = 'Резерв Stage 11';
const testLetter = 'Тестовое письмо для проверки обновления.';
const digest = (bytes, algorithm = 'sha256') => createHash(algorithm).update(bytes).digest('hex');

const button = (page, name) => page.getByRole('button', { name, exact: true });
const field = page => page.getByRole('textbox').filter({ visible: true });
const nav = (page, name) => page.getByRole('button', { name: new RegExp('^' + name + '(\\s|$)') }).last();

async function openApp(page, base, expectedHash) {
  const bundle = page.waitForResponse(response => new URL(response.url()).pathname === '/main.dart.js');
  await page.goto(base);
  const response = await bundle;
  assert.equal(response.headers()['cache-control'], 'no-store');
  assert.equal(await response.fromServiceWorker(), false);
  assert.equal(digest(await response.body()), expectedHash);
  await page.locator('flt-semantics-placeholder').waitFor({ state: 'attached' });
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder').click());
  await nav(page, 'Главная').waitFor();
}

async function waitLegacy(page, predicate, arg) {
  await page.waitForFunction(([key, fn, value]) => {
    const data = JSON.parse(localStorage.getItem(key) || '{}');
    return new Function('data', 'value', 'return (' + fn + ')(data, value)')(data, value);
  }, [storageKey, String(predicate), arg]);
}

// Flutter Web focuses the semantic <input> first and attaches its text
// editing strategy asynchronously, so input sent immediately after the click
// can be dropped. Type with real key events and confirm the focused value.
async function typeIn(page, textbox, value) {
  await textbox.click();
  await page.waitForFunction(() => {
    const active = document.activeElement;
    return active && (active.tagName === 'INPUT' || active.tagName === 'TEXTAREA');
  });
  let observed;
  for (let attempt = 0; attempt < 5; attempt++) {
    await page.keyboard.press('Control+a');
    await page.keyboard.type(value);
    await page.waitForTimeout(150);
    observed = await page.evaluate(() => document.activeElement.value);
    if (observed === value) return;
  }
  throw new Error('Text field holds ' + JSON.stringify(observed) + ' instead of ' + JSON.stringify(value));
}

async function createLegacyData(page) {
  await nav(page, 'Цели').click();
  await button(page, 'Создать цель').first().click();
  await typeIn(page, page.getByRole('textbox').first(), testGoal);
  await typeIn(page, page.getByRole('textbox').nth(1), '1000000');
  await button(page, 'Написать письмо').click();
  await typeIn(page, page.getByRole('textbox').last(), testLetter);
  await button(page, 'Сохранить письмо').click();
  await button(page, 'Создать цель').click();
  await waitLegacy(page, (data, name) => data.goals?.some(goal => goal.name === name), testGoal);
  await nav(page, 'Главная').click();

  await button(page, 'Добавить деньги').click();
  await typeIn(page, field(page).first(), '150001');
  await button(page, 'Пополнить').last().click();
  await waitLegacy(page, data => data.transactions?.length === 1);
  await button(page, 'Забрать из копилки').click();
  await typeIn(page, field(page).first(), '23002');
  await button(page, 'Забрать из копилки').last().click();
  await waitLegacy(page, data => data.transactions?.length === 2);

  // Production Stage 09 cannot refresh CBU rates on Web. Supply a synthetic
  // legacy cache entry to exercise the real migration of existing snapshots.
  return page.evaluate(({ key, name, database }) => {
    const data = JSON.parse(localStorage.getItem(key));
    const goal = data.goals.find(row => row.name === name);
    const now = Date.now();
    data.settings = { ...data.settings, color_theme: 'ocean', display_currency: 'USD' };
    data.exchange_rates = [{
      source: 'USD', target: 'UZS', num: '123456789', den: '10000',
      display: '12345.6789', provider_id: 'cbu', provider_label: 'ЦБ РУз',
      is_official: true, is_test_fixture: false,
      effective_at_ms: now, retrieved_at_ms: now,
    }];
    // Add a valid historical cross-currency deposit to verify the audit
    // columns and retain the tracked balance of the two UI-written operations.
    const tx = data.transactions.find(row => row.kind === 'deposit');
    Object.assign(tx, {
      amount_minor: '150001', original_amount_minor: '1215', original_currency: 'USD',
      rate_numerator: '150001', rate_denominator: '1215', rate_display: '12345.7613',
      rate_provider: 'cbu', rate_effective_at_ms: now, rate_retrieved_at_ms: now,
    });
    // A second legacy goal tests exact string representation at a supported
    // high value without affecting selection of the UI-created featured goal.
    data.goals.push({
      ...goal, id: 'stage11-precision', name: 'Точный целевой остаток',
      target_minor: '899999999999999', saved_minor: '0', is_featured: false,
    });
    const raw = JSON.stringify(data);
    localStorage.setItem(key, raw);
    return indexedDB.databases().then(databases => ({
      raw, databases: databases.filter(db => db.name === database),
    }));
  }, { key: storageKey, name: testGoal, database: dbName });
}

async function readDb(page) {
  return page.evaluate(async name => {
    // Listing is read-only. Do not open a nonexistent DB as a probe.
    if (!(await indexedDB.databases()).some(database => database.name === name)) return null;
    const database = await new Promise((resolve, reject) => {
      const request = indexedDB.open(name);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    try {
      const stores = [...database.objectStoreNames];
      const tx = database.transaction(stores, 'readonly');
      const entries = await Promise.all(stores.map(store => new Promise((resolve, reject) => {
        const request = tx.objectStore(store).getAll();
        request.onsuccess = () => resolve([store, request.result]);
        request.onerror = () => reject(request.error);
      })));
      return { version: database.version, ...Object.fromEntries(entries) };
    } finally {
      database.close();
    }
  }, dbName);
}

async function verifyMigrated(page, raw) {
  const legacy = JSON.parse(raw);
  const state = await readDb(page);
  assert.equal(state.version, 2);
  assert.deepEqual(state.goal_images, []);
  assert.equal(state.meta.find(row => row.key === 'migration_v1_complete')?.value, true);
  assert.equal(state.meta.find(row => row.key === 'schema_version')?.value, 1);
  const byId = rows => [...rows].sort((a, b) => a.id.localeCompare(b.id));
  assert.deepEqual(byId(state.goals), byId(legacy.goals));
  assert.deepEqual(byId(state.transactions), byId(legacy.transactions));
  assert.deepEqual(state.savings_plans, legacy.savings_plans || []);
  assert.deepEqual(state.future_me_letters, Object.entries(legacy.future_me_letters)
    .map(([goal_id, letter]) => ({ goal_id, ...letter })));
  assert.deepEqual(Object.fromEntries(state.settings.map(row => [row.key, row.value])), legacy.settings);
  assert.deepEqual(state.exchange_rates, legacy.exchange_rates.map(rate => ({
    pair_key: rate.source + '->' + rate.target, ...rate,
  })));
  assert.equal(await page.evaluate(key => localStorage.getItem(key), storageKey), raw);
  return state;
}

async function exportAndCheck(page, expected) {
  await nav(page, 'Настройки').click();
  // Flutter only builds semantics for on-screen widgets; scroll to the export.
  const note = page.getByRole('group', { name: /Фотографии целей в файл не входят/ });
  for (let step = 0; step < 30 && !(await note.count()); step++) {
    await page.mouse.move(195, 420);
    await page.mouse.wheel(0, 300);
    await page.waitForTimeout(120);
  }
  await note.waitFor();
  const [download] = await Promise.all([
    page.waitForEvent('download'),
    button(page, 'Экспорт в JSON').click(),
  ]);
  const doc = JSON.parse(await fs.readFile(await download.path(), 'utf8'));
  assert.equal(doc.format, 'nexus-pig-export');
  assert.equal(doc.schema_version, 2);
  assert.equal(doc.app.database_schema, 'indexeddb-v2');
  assert.equal(doc.includes_goal_images, false);
  assert.equal(doc.goals.find(row => row.name === testGoal).saved_minor, '126999');
  assert.equal(doc.goals.find(row => row.id === 'stage11-precision').target_minor, '899999999999999');
  assert.deepEqual(doc.transactions, expected.transactions);
  assert.deepEqual(doc.future_me_letters, expected.future_me_letters);
}

const mime = {
  '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json',
  '.wasm': 'application/wasm', '.otf': 'font/otf', '.ttf': 'font/ttf',
  '.png': 'image/png',
};

async function main() {
  assert.ok(production && manifestPath && candidate, 'Pass production, manifest and candidate paths');
  const files = JSON.parse(await fs.readFile(manifestPath));
  for (const file of files) {
    const bytes = await fs.readFile(path.join(production, file.path));
    assert.equal(digest(bytes, 'sha1'), file.sha, file.path);
  }
  const oldHash = digest(await fs.readFile(path.join(production, 'main.dart.js')));
  const newHash = digest(await fs.readFile(path.join(candidate, 'main.dart.js')));
  assert.notEqual(oldHash, newHash);
  console.log('PASS', files.length, 'production files match Netlify deployment manifest', oldHash);
  let root = production;
  const server = http.createServer(async (request, response) => {
    try {
      const pathname = new URL(request.url, 'http://127.0.0.1').pathname;
      const relative = pathname === '/' ? '/index.html' : pathname;
      const body = await fs.readFile(path.join(root, relative));
      response.writeHead(200, {
        'Cache-Control': 'no-store',
        'Content-Type': mime[path.extname(relative)] || 'application/octet-stream',
      });
      response.end(body);
    } catch {
      response.writeHead(404, { 'Cache-Control': 'no-store' });
      response.end();
    }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = 'http://127.0.0.1:' + server.address().port;
  const browser = await chromium.launch({ executablePath: process.env.CHROME || undefined });
  let activePage;
  try {
    for (const interruptWrite of [0, 1, 2]) {
      root = production;
      const context = await browser.newContext({
        viewport: { width: 450, height: 1000 }, locale: 'ru-RU',
      });
      const page = activePage = await context.newPage();
      page.setDefaultTimeout(15000);
      await openApp(page, base, oldHash);
      const { raw, databases } = await createLegacyData(page);
      assert.deepEqual(databases, []);
      const before = JSON.parse(raw);
      const goal = before.goals.find(row => row.name === testGoal);
      assert.equal(goal.saved_minor, '126999');
      assert.equal(before.future_me_letters[goal.id].body, testLetter);
      assert.equal(before.transactions.length, 2);
      assert.deepEqual(before.savings_plans || [], []);
      assert.equal(await page.evaluate(key => localStorage.getItem(key), storageKey), raw);
      console.log('PASS Stage 09 UI wrote a goal, letter, deposit and withdrawal to localStorage; no IndexedDB');

      root = candidate;
      if (interruptWrite) {
        // Inject one browser-level transaction abort after the app has queued
        // all writes. A session flag keeps the next navigation unmodified.
        const init = await page.context().addInitScript(({ targetWrite, name }) => {
          if (sessionStorage.getItem('stage11-aborted')) return;
          let writeCount = 0;
          const original = IDBDatabase.prototype.transaction;
          IDBDatabase.prototype.transaction = function (stores, mode, options) {
            const tx = original.call(this, stores, mode, options);
            if (this.name === name && mode === 'readwrite' && ++writeCount === targetWrite) {
              queueMicrotask(() => {
                tx.abort();
                sessionStorage.setItem('stage11-aborted', 'true');
              });
            }
            return tx;
          };
        }, { targetWrite: interruptWrite, name: dbName });
        await page.goto(base);
        await page.waitForFunction(() => sessionStorage.getItem('stage11-aborted') === 'true');
        const partial = await readDb(page);
        assert.ok(!partial.meta.some(row => row.key === 'migration_v1_complete'));
        assert.equal(partial.transactions.length, interruptWrite === 1 ? 0 : 2);
        assert.equal(await page.evaluate(key => localStorage.getItem(key), storageKey), raw);
        assert.ok(init === undefined || typeof init.dispose === 'function');
      }
      await openApp(page, base, newHash);
      const expected = await verifyMigrated(page, raw);
      await openApp(page, base, newHash);
      assert.deepEqual(await verifyMigrated(page, raw), expected);
      if (!interruptWrite) {
        await button(page, 'План накоплений').click();
        await page.getByText(/План накоплений/).first().waitFor();
        await button(page, 'Назад').click();
        await exportAndCheck(page, expected);
      }
      console.log('PASS', interruptWrite ? 'migration recovered after abort of write ' + interruptWrite
        : 'same-origin upgrade, exact data, untouched legacy backup, stable reload, planner and JSON export');
      await context.close();
    }
  } catch (error) {
    if (process.env.FAIL_SCREENSHOT && activePage) {
      await activePage.screenshot({ path: process.env.FAIL_SCREENSHOT }).catch(() => {});
    }
    if (activePage) console.error((await activePage.locator('body').ariaSnapshot()).slice(0, 4000));
    throw error;
  } finally {
    await browser.close();
    server.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
