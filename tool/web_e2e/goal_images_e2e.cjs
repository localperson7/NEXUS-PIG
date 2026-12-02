// NEXUS PIG Stage 10.1 — Web goal image E2E (real Chromium, real IndexedDB,
// real <input type=file>). Serve `build/web` first, then:
//
//   NODE_PATH=<dir containing playwright> node tool/web_e2e/goal_images_e2e.cjs \
//     http://127.0.0.1:8791 <screenshot-output-dir>
//
// Env: CHROME=<chrome executable> (optional, defaults to Playwright's Chromium).
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('assert/strict');
const { chromium } = require('playwright');

const BASE = (process.argv[2] || 'http://127.0.0.1:8791').replace(/\/$/, '');
const OUT = process.argv[3] || fs.mkdtempSync(path.join(os.tmpdir(), 'nexus-e2e-'));
const FIXTURES = path.join(__dirname, '..', '..', 'test', 'fixtures', 'goal_images');
const PROFILE = fs.mkdtempSync(path.join(os.tmpdir(), 'nexus-profile-'));
const THEMES = ['emerald', 'amethyst', 'crimson', 'ocean', 'monochrome'];
fs.mkdirSync(OUT, { recursive: true });

const results = [];
let currentPage = null;
async function check(name, fn) {
  try {
    await fn();
    results.push(['PASS', name]);
    console.log('PASS', name);
  } catch (error) {
    results.push(['FAIL', name, String(error && error.stack || error)]);
    if (currentPage) {
      const shot = path.join(OUT, 'fail_' + name.replace(/[^a-z0-9]+/gi, '_') + '.png');
      await currentPage.screenshot({ path: shot }).catch(() => {});
    }
    console.log('FAIL', name, '\n  ', String(error && error.message || error));
  }
}

async function launch(viewport = { width: 390, height: 844 }) {
  const ctx = await chromium.launchPersistentContext(PROFILE, {
    executablePath: process.env.CHROME || undefined,
    viewport,
    deviceScaleFactor: 3,
    isMobile: true,
    hasTouch: true,
    locale: 'ru-RU',
  });
  const page = ctx.pages()[0] || (await ctx.newPage());
  page.on('pageerror', (e) => console.log('  [pageerror]', e.message));
  currentPage = page;
  return { ctx, page };
}

async function openApp(page) {
  await page.goto(BASE + '/');
  await page.waitForSelector('flt-semantics-placeholder', { state: 'attached', timeout: 60000 });
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder').click());
  await nav(page, 'Главная').waitFor({ timeout: 30000 });
  await page.waitForTimeout(600);
}

const btn = (page, name, exact = true) => page.getByRole('button', { name, exact });
// Bottom navigation items expose "<label>\n<label>" as their accessible name.
const nav = (page, label) =>
  page.getByRole('button', { name: new RegExp('^' + label + '(\\s|$)') }).last();
const settle = (page, ms = 700) => page.waitForTimeout(ms);
const tab = (page, label) =>
  page
    .getByRole('button', { name: new RegExp('^' + label) })
    .or(page.getByRole('tab', { name: new RegExp('^' + label) }))
    .first();

async function idb(page, fn, arg) {
  return page.evaluate(
    ([src, a]) =>
      new Promise((resolve, reject) => {
        const req = indexedDB.open('nexus_pig_db');
        req.onerror = () => reject(req.error);
        req.onsuccess = async () => {
          const db = req.result;
          try {
            const AsyncFunction = Object.getPrototypeOf(async () => {}).constructor;
            resolve(await new AsyncFunction('db', 'arg', src)(db, a));
          } catch (e) {
            reject(e);
          } finally {
            db.close();
          }
        };
      }),
    [fn, arg],
  );
}

const READ_STATE = `
  const all = (store) => new Promise((res, rej) => {
    if (!db.objectStoreNames.contains(store)) return res(null);
    const r = db.transaction([store], 'readonly').objectStore(store).getAll();
    r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error);
  });
  const images = await all('goal_images');
  return {
    version: db.version,
    stores: [...db.objectStoreNames].sort(),
    goals: await all('goals'),
    transactions: await all('transactions'),
    settings: await all('settings'),
    images: images && images.map((i) => ({ id: i.id, mime: i.mime,
      width: i.width, height: i.height, bytes: i.data.byteLength })),
  };`;

async function state(page) {
  return idb(page, READ_STATE);
}

async function setTheme(page, id) {
  await idb(page, `
    return new Promise((res, rej) => {
      const tx = db.transaction(['settings'], 'readwrite');
      tx.objectStore('settings').put({ key: 'color_theme', value: arg });
      tx.oncomplete = () => res(true); tx.onerror = () => rej(tx.error);
    });`, id);
}

async function chooseFile(page, buttonName, file) {
  const [chooser] = await Promise.all([
    page.waitForEvent('filechooser', { timeout: 10000 }),
    btn(page, buttonName).click(),
  ]);
  const accept = await chooser.element().getAttribute('accept');
  await chooser.setFiles(file);
  return accept;
}

// Flutter exposes long labels either as text content or as aria-label.
async function waitCaption(page, text, timeout = 15000) {
  await page.waitForFunction(
    (t) =>
      [...document.querySelectorAll('flt-semantics, flt-semantics *')].some(
        (e) =>
          (e.getAttribute('aria-label') || '').includes(t) ||
          (e.childElementCount === 0 && (e.textContent || '').includes(t)),
      ),
    text,
    { timeout },
  );
}

async function makeBrowserImage(page, width, height, file) {
  const b64 = await page.evaluate(
    async ([w, h]) => {
      const c = document.createElement('canvas');
      c.width = w;
      c.height = h;
      const g = c.getContext('2d');
      const grd = g.createLinearGradient(0, 0, w, h);
      grd.addColorStop(0, '#1f6f5c');
      grd.addColorStop(1, '#e0b84a');
      g.fillStyle = grd;
      g.fillRect(0, 0, w, h);
      g.fillStyle = 'rgba(255,255,255,0.85)';
      g.beginPath();
      g.arc(w / 2, h / 2, Math.min(w, h) / 4, 0, Math.PI * 2);
      g.fill();
      for (let i = 0; i < 300; i++) {
        g.fillStyle = 'hsla(' + ((i * 37) % 360) + ',70%,50%,0.35)';
        g.fillRect((i * 97) % w, (i * 53) % h, w / 12, h / 14);
      }
      const blob = await new Promise((r) => c.toBlob(r, 'image/jpeg', 0.95));
      const buf = new Uint8Array(await blob.arrayBuffer());
      let s = '';
      for (let i = 0; i < buf.length; i += 0x8000) {
        s += String.fromCharCode.apply(null, buf.subarray(i, i + 0x8000));
      }
      return btoa(s);
    },
    [width, height],
  );
  fs.writeFileSync(file, Buffer.from(b64, 'base64'));
  return file;
}

function seedV1(page) {
  // Exact Stage 10 (IndexedDB v1) layout with an owner's existing records.
  return page.evaluate(
    () =>
      new Promise((resolve, reject) => {
        const req = indexedDB.open('nexus_pig_db', 1);
        req.onupgradeneeded = () => {
          const keys = { goals: 'id', transactions: 'id', savings_plans: 'id',
            future_me_letters: 'goal_id', exchange_rates: 'pair_key',
            settings: 'key', meta: 'key' };
          for (const [n, k] of Object.entries(keys)) {
            req.result.createObjectStore(n, { keyPath: k });
          }
        };
        req.onsuccess = () => {
          const db = req.result;
          const tx = db.transaction(['goals', 'transactions', 'settings', 'meta'], 'readwrite');
          const now = Date.UTC(2026, 10, 30);
          const goal = (id, name, target, saved, featured) => ({ id, name,
            target_minor: String(target), saved_minor: String(saved), currency: 'USD',
            deadline_iso: null, image_ref: null, is_featured: featured,
            created_at_ms: now, updated_at_ms: now });
          tx.objectStore('goals').put(goal('seed-reserve', 'Резерв', 100000, 12550, true));
          tx.objectStore('goals').put(goal('seed-done', 'Наушники', 10000, 10000, false));
          const t = (id, goalId, amount) => ({ id, goal_id: goalId, kind: 'deposit',
            amount_minor: String(amount), currency: 'USD', note: 'seed',
            created_at_ms: now, reversed_transaction_id: null, idempotency_key: null,
            original_amount_minor: null, original_currency: null, rate_numerator: null,
            rate_denominator: null, rate_display: null, rate_provider: null,
            rate_effective_at_ms: null, rate_retrieved_at_ms: null });
          tx.objectStore('transactions').put(t('seed-tx-1', 'seed-reserve', 12550));
          tx.objectStore('transactions').put(t('seed-tx-2', 'seed-done', 10000));
          tx.objectStore('settings').put({ key: 'color_theme', value: 'emerald' });
          tx.objectStore('meta').put({ key: 'schema_version', value: 1 });
          tx.objectStore('meta').put({ key: 'migration_v1_complete', value: true });
          tx.objectStore('meta').put({ key: 'migrated_at_ms', value: now });
          tx.oncomplete = () => { db.close(); resolve(true); };
          tx.onerror = () => reject(tx.error);
        };
        req.onerror = () => reject(req.error);
      }),
  );
}

async function openGoals(page) {
  await nav(page, 'Цели').click();
  await settle(page);
}

async function editGoal(page, index = 0) {
  await btn(page, 'Изменить').nth(index).click();
  await btn(page, 'Сохранить изменения').waitFor({ timeout: 10000 }).catch(() => {});
  await settle(page);
}

(async () => {
  const tmpImages = fs.mkdtempSync(path.join(os.tmpdir(), 'nexus-img-'));
  let { ctx, page } = await launch();

  // ——— 0. Seed a Stage 10 (v1) database exactly as an existing user has it.
  await page.goto(BASE + '/manifest.json');
  await seedV1(page);
  const large = await makeBrowserImage(page, 4032, 3024, path.join(tmpImages, 'iphone_12mp.jpg'));
  const portrait = await makeBrowserImage(page, 1200, 1600, path.join(tmpImages, 'portrait.jpg'));
  const landscape = await makeBrowserImage(page, 1600, 900, path.join(tmpImages, 'landscape.jpg'));
  await openApp(page);

  await check('12. IndexedDB v1→v2 upgrade keeps goals, transactions, settings', async () => {
    const s = await state(page);
    assert.equal(s.version, 2);
    assert.ok(s.stores.includes('goal_images'));
    assert.deepEqual(s.goals.map((g) => g.id).sort(), ['seed-done', 'seed-reserve']);
    assert.equal(s.goals.find((g) => g.id === 'seed-reserve').saved_minor, '12550');
    assert.equal(s.transactions.length, 2);
    assert.equal(s.settings.find((r) => r.key === 'color_theme').value, 'emerald');
    assert.deepEqual(s.images, []);
  });

  await openGoals(page);
  await page.screenshot({ path: path.join(OUT, '01_goals_before.png') });
  await editGoal(page, 0);

  await check('2. Cancelling the native picker leaves the form unchanged', async () => {
    const [chooser] = await Promise.all([
      page.waitForEvent('filechooser', { timeout: 10000 }),
      btn(page, 'Выбрать фото').click(),
    ]);
    await chooser.setFiles([]);
    await settle(page);
    await waitCaption(page, 'Фото покупки');
    await btn(page, 'Выбрать фото').waitFor();
    const leftovers = await page.evaluate(() => document.querySelectorAll('input[type=file]').length);
    assert.equal(leftovers, 0, 'hidden file input must be removed after cancel');
  });

  await check('8. Unsupported format shows a Russian error', async () => {
    await chooseFile(page, 'Выбрать фото', path.join(FIXTURES, 'not_image.txt'));
    await waitCaption(page, 'Неподдерживаемый формат');
  });

  await check('9. Corrupt image shows a Russian error', async () => {
    await chooseFile(page, 'Выбрать фото', path.join(FIXTURES, 'corrupt.jpg'));
    await waitCaption(page, 'файл повреждён');
  });

  await check('HEIC in Chromium shows conversion guidance', async () => {
    await chooseFile(page, 'Выбрать фото', path.join(FIXTURES, 'sample.heic'));
    await waitCaption(page, 'HEIC');
  });

  await check('11. Quota exhaustion keeps the goal unchanged with a clear message', async () => {
    // Chromium caches the quota once the origin's IndexedDB is opened, so
    // restart the browser and override it before the app loads. A quota just
    // above current usage lets existing data load while the ~200 KB photo
    // write aborts with a real QuotaExceededError (a nearly full iPhone).
    const usage = await page.evaluate(async () => (await navigator.storage.estimate()).usage);
    await ctx.close();
    ({ ctx, page } = await launch());
    const cdp = await ctx.newCDPSession(page);
    const origin = new URL(BASE).origin;
    await cdp.send('Storage.overrideQuotaForOrigin', { origin, quotaSize: usage + 32 * 1024 });
    try {
      await openApp(page);
      await openGoals(page);
      await editGoal(page, 0);
      await chooseFile(page, 'Выбрать фото', large);
      await waitCaption(page, 'Фото выбрано');
      await btn(page, 'Сохранить изменения').click();
      await waitCaption(page, 'Недостаточно места');
      await page.screenshot({ path: path.join(OUT, '02b_studio_quota_error.png') });
    } finally {
      await cdp.send('Storage.overrideQuotaForOrigin', { origin });
    }
    const s = await state(page);
    assert.equal(s.images.length, 0);
    assert.equal(s.goals.find((g) => g.id === 'seed-reserve').image_ref, null);
    assert.equal(s.transactions.length, 2);
    await ctx.close(); // restart again with the normal quota
    ({ ctx, page } = await launch());
    await openApp(page);
    await openGoals(page);
    await editGoal(page, 0);
  });

  await check('1/10. Selecting a 12 MP photo opens image/* chooser and previews', async () => {
    const accept = await chooseFile(page, 'Выбрать фото', large);
    assert.equal(accept, 'image/*,.heic,.heif');
    await waitCaption(page, 'Фото выбрано');
    await btn(page, 'Заменить').waitFor();
    await settle(page, 900);
    await page.screenshot({ path: path.join(OUT, '02_studio_preview_390.png') });
  });

  await check('3. Saving stores a downsized JPEG in goal_images', async () => {
    await btn(page, 'Сохранить изменения').click();
    await nav(page, 'Цели').waitFor();
    await settle(page, 1200);
    const s = await state(page);
    assert.equal(s.images.length, 1);
    const img = s.images[0];
    assert.match(img.id, /^web-[0-9a-f]{32}\.jpg$/);
    assert.equal(img.mime, 'image/jpeg');
    assert.equal(Math.max(img.width, img.height), 1280);
    assert.ok(img.bytes < 1024 * 1024, 'stored bytes ' + img.bytes);
    assert.equal(s.goals.find((g) => g.id === 'seed-reserve').image_ref, img.id);
    assert.equal(s.transactions.length, 2);
    await page.screenshot({ path: path.join(OUT, '03_goals_with_image.png') });
  });

  // ——— Browser restart: close the whole browser, relaunch the same profile.
  await ctx.close();
  ({ ctx, page } = await launch());
  await openApp(page);

  await check('4. Image persists after a full browser restart', async () => {
    const s = await state(page);
    assert.equal(s.images.length, 1);
    assert.equal(s.goals.find((g) => g.id === 'seed-reserve').image_ref, s.images[0].id);
    await settle(page, 1200);
    await page.screenshot({ path: path.join(OUT, '04_home_after_restart.png') });
  });

  let firstRef;
  await check('5. Replacing swaps the image and removes the old record', async () => {
    firstRef = (await state(page)).images[0].id;
    await openGoals(page);
    await editGoal(page, 0);
    await chooseFile(page, 'Заменить', portrait);
    await waitCaption(page, 'Фото выбрано');
    await settle(page, 900);
    await page.screenshot({ path: path.join(OUT, '05_studio_replace.png') });
    await btn(page, 'Сохранить изменения').click();
    await nav(page, 'Цели').waitFor();
    await settle(page, 1200);
    const s = await state(page);
    assert.equal(s.images.length, 1);
    assert.notEqual(s.images[0].id, firstRef);
    assert.equal(s.images[0].width, 960);
    assert.equal(s.images[0].height, 1280);
  });

  await check('6. Removing the image clears the goal and deletes bytes', async () => {
    await editGoal(page, 0);
    await btn(page, 'Удалить').first().click();
    await waitCaption(page, 'Фото покупки');
    await btn(page, 'Сохранить изменения').click();
    await nav(page, 'Цели').waitFor();
    await settle(page, 1000);
    const s = await state(page);
    assert.equal(s.images.length, 0);
    assert.equal(s.goals.find((g) => g.id === 'seed-reserve').image_ref, null);
    await page.screenshot({ path: path.join(OUT, '06_goals_image_removed.png') });
  });

  await check('Completed goal accepts an image (Goals → Completed)', async () => {
    await tab(page, 'Выполнено').click();
    await settle(page);
    await editGoal(page, 0);
    await chooseFile(page, 'Выбрать фото', landscape);
    await waitCaption(page, 'Фото выбрано');
    await btn(page, 'Сохранить изменения').click();
    await nav(page, 'Цели').waitFor();
    await settle(page, 1200);
    const s = await state(page);
    assert.equal(s.images.length, 1);
    const done = s.goals.find((g) => g.id === 'seed-done');
    assert.equal(done.image_ref, s.images[0].id);
    assert.equal(done.saved_minor, '10000');
    await page.screenshot({ path: path.join(OUT, '07_goals_completed_with_image.png') });
  });

  // Give the active goal a portrait image again for theme/viewport QA.
  await tab(page, 'Активные').click();
  await settle(page);
  await editGoal(page, 0);
  await chooseFile(page, 'Выбрать фото', portrait);
  await waitCaption(page, 'Фото выбрано');
  await btn(page, 'Сохранить изменения').click();
  await nav(page, 'Цели').waitFor();
  await settle(page, 1000);

  await check('13. Artwork renders in all five themes', async () => {
    for (const theme of THEMES) {
      await setTheme(page, theme);
      await openApp(page);
      await settle(page, 1200);
      await page.screenshot({ path: path.join(OUT, `08_home_theme_${theme}.png`) });
      await openGoals(page);
      await settle(page, 900);
      await page.screenshot({ path: path.join(OUT, `08_goals_theme_${theme}.png`) });
    }
    await setTheme(page, 'emerald');
    const s = await state(page);
    assert.equal(s.images.length, 2);
  });

  await ctx.close();

  await check('14. Narrow screens: studio preview, home and goals', async () => {
    for (const vp of [
      { width: 360, height: 800 },
      { width: 390, height: 844 },
      { width: 430, height: 932 },
    ]) {
      const session = await launch(vp);
      await openApp(session.page);
      await settle(session.page, 1200);
      const tag = `${vp.width}x${vp.height}`;
      await session.page.screenshot({ path: path.join(OUT, `09_home_${tag}.png`) });
      await openGoals(session.page);
      await session.page.screenshot({ path: path.join(OUT, `09_goals_${tag}.png`) });
      await editGoal(session.page, 0);
      await settle(session.page, 900);
      await session.page.screenshot({ path: path.join(OUT, `09_studio_${tag}.png`) });
      const overflow = await session.page.evaluate(
        () => document.documentElement.scrollWidth > window.innerWidth,
      );
      assert.equal(overflow, false, 'horizontal overflow at ' + tag);
      await session.ctx.close();
    }
  });

  ({ ctx, page } = await launch());
  await openApp(page);

  await check('15. Settings export discloses that photos are not included', async () => {
    await nav(page, 'Настройки').click();
    await settle(page);
    await page.mouse.move(195, 420);
    for (let i = 0; i < 8; i++) {
      await page.mouse.wheel(0, 600);
      await settle(page, 250);
    }
    await waitCaption(page, 'Фотографии целей в файл не входят');
    await page.screenshot({ path: path.join(OUT, '10_settings_export.png') });
  });

  await check('7. Deleting a goal with an image deletes its stored image', async () => {
    await openGoals(page);
    const before = await state(page);
    const active = before.goals.find((g) => g.id === 'seed-reserve');
    assert.ok(active.image_ref);
    await btn(page, 'Удалить').first().click();
    await settle(page);
    await page.getByRole('button', { name: /Удалить/ }).last().click();
    await settle(page, 1200);
    const s = await state(page);
    assert.equal(s.goals.some((g) => g.id === 'seed-reserve'), false);
    assert.equal(s.images.some((i) => i.id === active.image_ref), false);
    assert.equal(s.images.length, 1, 'other goal image must remain');
    assert.equal(s.transactions.some((t) => t.goal_id === 'seed-done'), true);
  });

  await ctx.close();
  fs.rmSync(PROFILE, { recursive: true, force: true });
  fs.writeFileSync(path.join(OUT, 'results.json'), JSON.stringify(results, null, 2));
  const failed = results.filter((r) => r[0] === 'FAIL').length;
  console.log(`\n${results.length - failed}/${results.length} passed; screenshots in ${OUT}`);
  process.exit(failed ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(2);
});
