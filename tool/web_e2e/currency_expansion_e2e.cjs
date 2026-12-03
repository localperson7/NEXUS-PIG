// Serve a release build on loopback. See README for the command.
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const os = require('node:os');
const path = require('node:path');
const { chromium } = require('playwright');

const base = process.argv[2] || 'http://127.0.0.1:8791';
const out = path.resolve(process.argv[3] || 'dist/v1.1-currency-qa/browser');
const legacyKey = 'nexus_pig_store_v1';
const quotes = [
  { Ccy: 'USD', Nominal: '1', Rate: '12000.00', Date: '02.12.2026' },
  { Ccy: 'EUR', Nominal: '1', Rate: '13000.00', Date: '02.12.2026' },
  { Ccy: 'RUB', Nominal: '100', Rate: '15000.00', Date: '02.12.2026' },
  { Ccy: 'BYN', Nominal: '10', Rate: '40000.00', Date: '01.12.2026' },
];
const previousBalance = '25000';
const previousGoalName = 'Резерв до обновления';
const now = Date.UTC(2026, 11, 1, 12);
const oldPayload = JSON.stringify({
  schema_version: 1,
  goals: [{
    id: 'before-v11', name: previousGoalName, currency: 'UZS',
    target_minor: '100000', saved_minor: previousBalance,
    is_featured: true, created_at_ms: now, updated_at_ms: now,
  }],
  transactions: [{
    id: 'existing-deposit', goal_id: 'before-v11', kind: 'deposit',
    amount_minor: previousBalance, currency: 'UZS', created_at_ms: now,
  }],
  savings_plans: [],
  settings: { display_currency: 'USD', color_theme: 'emerald' },
});

const button = (page, name) => page.getByRole('button', { name, exact: true });
const nav = (page, name) =>
  page.getByRole('button', { name: new RegExp('^' + name + '(\\s|$)') }).last();
const checkBox = (page, code) =>
  page.getByRole('checkbox', { name: new RegExp('^' + code + '(\\s|$)') }).first();

async function openApp(page) {
  await page.goto(base);
  const semantics = page.locator('flt-semantics-placeholder');
  await semantics.waitFor({ state: 'attached' });
  await semantics.evaluate(element => element.click());
  await nav(page, 'Главная').waitFor();
}

async function readStore(page, store) {
  return page.evaluate(async storeName => {
    const databases = await indexedDB.databases();
    const listed = databases.find(db => db.name === 'nexus_pig_db');
    if (!listed) return null;
    const db = await new Promise((resolve, reject) => {
      const request = indexedDB.open(listed.name);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    try {
      const records = await new Promise((resolve, reject) => {
        const request = db.transaction(storeName).objectStore(storeName).getAll();
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
      return { version: db.version, records };
    } finally {
      db.close();
    }
  }, store);
}

async function waitForStore(page, store, predicate) {
  for (let attempt = 0; attempt < 40; attempt++) {
    const result = await readStore(page, store);
    if (result && predicate(result.records)) return result;
    await page.waitForTimeout(100);
  }
  const observed = await readStore(page, store);
  throw new Error('Unexpected state in ' + store + ': ' + JSON.stringify(observed));
}

async function settings(page, expected) {
  const state = await waitForStore(page, 'settings', rows => {
    const values = Object.fromEntries(rows.map(row => [row.key, row.value]));
    return Object.entries(expected).every(([key, value]) => values[key] === value);
  });
  assert.equal(state.version, 2);
}

async function clickCurrency(page, code, inSavings = false) {
  const name = inSavings ? new RegExp('^Отображать в ' + code + '(\\s|$)')
    : new RegExp('^' + code + ' ·');
  await page.getByRole('button', { name }).last().click();
}

// Flutter Web focuses the semantic <input> first and attaches its text
// editing strategy asynchronously, so keystrokes sent immediately after the
// click can be dropped. Type with real key events and confirm that the
// focused field holds exactly the value before continuing.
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

// Flutter only builds semantics for on-screen widgets, so wheel-scroll the
// active list until the target is present.
async function scrollTo(page, locator) {
  for (let step = 0; step < 30; step++) {
    if (await locator.count() > 0 && await locator.first().isVisible()) return;
    await page.mouse.move(195, 420);
    await page.mouse.wheel(0, 300);
    await page.waitForTimeout(120);
  }
  await locator.first().waitFor();
}

async function main() {
  await fs.mkdir(out, { recursive: true });
  const profile = await fs.mkdtemp(path.join(os.tmpdir(), 'nexus-v11-browser-'));
  let context;
  let page;
  const errors = [];
  async function launch() {
    context = await chromium.launchPersistentContext(profile, {
      executablePath: process.env.CHROME || undefined,
      viewport: { width: 390, height: 844 },
      locale: 'ru-RU',
      acceptDownloads: true,
    });
    await context.route('**/api/cbu-rates', route => route.fulfill({ json: quotes }));
    page = context.pages()[0];
    page.on('pageerror', error => errors.push(error.message));
    page.setDefaultTimeout(12000);
  }
  try {
    await launch();
    await page.goto(base + '/manifest.json');
    await page.evaluate(([key, json]) => localStorage.setItem(key, json), [legacyKey, oldPayload]);
    await openApp(page);
    const migrated = await waitForStore(page, 'goals', rows => rows.length === 1);
    assert.equal(migrated.version, 2);
    assert.equal(migrated.records[0].saved_minor, previousBalance);
    assert.equal(await page.evaluate(key => localStorage.getItem(key), legacyKey), oldPayload);
    assert.equal((await readStore(page, 'transactions')).records[0].id, 'existing-deposit');
    await nav(page, 'Настройки').click();
    await button(page, 'Обновить курсы').click();
    const rates = await waitForStore(page, 'exchange_rates', rows => rows.length === 20);
    const rubByn = rates.records.find(r => r.pair_key === 'RUB->BYN');
    assert.deepEqual([rubByn.num, rubByn.den], ['3', '80']);
    console.log('PASS legacy migration and 20 exact CBU pairs in real IndexedDB');

    await page.getByRole('heading', { name: 'Отображаемые валюты' }).scrollIntoViewIfNeeded();
    await checkBox(page, 'UZS').click();
    await checkBox(page, 'BYN').click();
    await settings(page, { display_currency: 'USD', visible_currencies: 'USD,EUR,RUB' });
    await button(page, 'RUB').click();
    await settings(page, { display_currency: 'RUB' });
    await checkBox(page, 'RUB').click();
    await settings(page, { display_currency: 'USD', visible_currencies: 'USD,EUR' });
    await checkBox(page, 'EUR').click();
    await settings(page, { visible_currencies: 'USD' });
    await page.getByRole('checkbox', { name: 'USD', disabled: true }).waitFor();
    for (const code of ['EUR', 'RUB', 'BYN']) await checkBox(page, code).click();
    await settings(page, { display_currency: 'USD', visible_currencies: 'USD,EUR,RUB,BYN' });
    await page.getByRole('heading', { name: 'Отображаемые валюты' }).scrollIntoViewIfNeeded();
    await page.screenshot({ path: path.join(out, '01-visible-currencies.png') });
    console.log('PASS settings visibility, primary fallback and last-currency guard');

    await nav(page, 'Главная').click();
    await page.getByRole('button', { name: new RegExp('^' + previousGoalName) }).first().waitFor();
    await button(page, 'Добавить деньги').click();
    await page.getByRole('button', { name: /^UZS \(валюта цели\)/ }).waitFor();
    await clickCurrency(page, 'BYN', true);
    await typeIn(page, page.getByRole('textbox').first(), '2.50');
    await page.getByText('10 000 UZS', { exact: true }).first().waitFor();
    await page.screenshot({ path: path.join(out, '02-byn-deposit.png') });
    await button(page, 'Подтвердить и пополнить').click();
    const deposits = await waitForStore(page, 'transactions', rows => rows.length === 2);
    const deposit = deposits.records.find(row => row.id !== 'existing-deposit');
    assert.deepEqual([deposit.currency, deposit.amount_minor, deposit.original_currency,
      deposit.original_amount_minor, deposit.rate_numerator, deposit.rate_denominator],
    ['UZS', '10000', 'BYN', '250', '4000', '1']);

    await button(page, 'Забрать из копилки').click();
    await clickCurrency(page, 'RUB', true);
    await typeIn(page, page.getByRole('textbox').first(), '10.00');
    await page.getByText('1 500 UZS', { exact: true }).first().waitFor();
    await page.screenshot({ path: path.join(out, '03-rub-withdrawal.png') });
    await page.getByRole('button', { name: /^Подтвердить и забрать/ }).click();
    const withdrawals = await waitForStore(page, 'transactions', rows => rows.length === 3);
    const withdrawal = withdrawals.records.find(row => row.kind === 'withdrawal');
    assert.deepEqual([withdrawal.amount_minor, withdrawal.original_currency, withdrawal.original_amount_minor],
      ['1500', 'RUB', '1000']);
    console.log('PASS BYN deposit and RUB withdrawal preserve an existing hidden UZS goal');

    await nav(page, 'Цели').click();
    await button(page, 'Новая').click();
    await clickCurrency(page, 'RUB');
    assert.equal(await page.getByRole('button', { name: /^UZS ·/ }).count(), 0);
    await typeIn(page, page.getByRole('textbox', { name: 'Введите название цели' }), 'Книги');
    await typeIn(page, page.getByRole('textbox', { name: '1 250.00' }), '123.45');
    await page.screenshot({ path: path.join(out, '04-rub-goal-studio.png') });
    await button(page, 'Создать цель').last().click();
    const goals = await waitForStore(page, 'goals', rows => rows.length === 2);
    const rubGoal = goals.records.find(goal => goal.name === 'Книги');
    assert.equal(rubGoal.currency, 'RUB');
    assert.equal(rubGoal.target_minor, '12345');

    await context.close();
    await launch();
    await openApp(page);
    assert.equal((await readStore(page, 'transactions')).records.length, 3);
    await settings(page, { display_currency: 'USD', visible_currencies: 'USD,EUR,RUB,BYN' });
    await nav(page, 'История').click();
    await page.getByRole('heading', { name: 'История' }).waitFor().catch(async () => {
      await page.getByText('История', { exact: true }).first().waitFor();
    });
    await page.screenshot({ path: path.join(out, '05-history-after-restart.png') });
    await nav(page, 'Настройки').click();
    await scrollTo(page, button(page, 'Экспорт в JSON'));
    const [download] = await Promise.all([
      page.waitForEvent('download'),
      button(page, 'Экспорт в JSON').click(),
    ]);
    const exported = JSON.parse(await fs.readFile(await download.path(), 'utf8'));
    assert.equal(exported.schema_version, 2);
    assert.deepEqual(exported.currencies, { UZS: 0, USD: 2, EUR: 2, RUB: 2, BYN: 2 });
    assert.deepEqual(exported.preferences.visible_currencies, ['USD', 'EUR', 'RUB', 'BYN']);
    assert.equal(exported.goals.find(goal => goal.id === 'before-v11').saved_minor, '33500');
    assert.equal(exported.transactions.length, 3);
    assert.deepEqual(errors, []);
    console.log('PASS goal selection, browser restart, history and exact JSON export');
  } catch (error) {
    if (page) {
      await page.screenshot({ path: path.join(out, 'failure.png') }).catch(() => {});
      console.error((await page.locator('body').ariaSnapshot()).slice(0, 6500));
    }
    throw error;
  } finally {
    await context?.close();
    await fs.rm(profile, { recursive: true, force: true });
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
