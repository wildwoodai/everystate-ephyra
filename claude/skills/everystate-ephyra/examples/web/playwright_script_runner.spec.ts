/**
 * Tier 2 Playwright Canonical Replay Runner (consumes `trace_to_seed.py --out-json` schemaVersion=1).
 *
 * Demonstrates:
 *   - Multi-tab browser context (`t1`, `t2`) with unified ordered `ConformObserver` collection
 *   - Deterministic network holding & out-of-order release via `fault_proxy.py`
 *   - Fail-fast on any console error, uncaught `pageerror`, or unmapped TLA+ action
 *   - Writing the combined JSONL trace for `everystate conform -json`
 */

import { test, expect, type Page } from '@playwright/test';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname } from 'node:path';

interface CanonicalStep {
  step: number;
  action: string;
  params: string[];
  raw: string;
}

interface CanonicalReplayScript {
  schemaVersion: number;
  spec: string;
  steps: CanonicalStep[];
}

async function faultControl(proxyUrl: string, path: string, body?: unknown): Promise<unknown> {
  const res = await fetch(`${proxyUrl}${path}`, {
    method: body === undefined ? 'GET' : 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!res.ok) {
    throw new Error(`fault_proxy ${path} failed (${res.status}): ${await res.text()}`);
  }
  return res.json();
}

test('replay canonical everystate/Ephyra script across two tabs', async ({ browser }) => {
  const scriptPath = process.env.REPLAY_SCRIPT_PATH;
  test.skip(!scriptPath, 'Set REPLAY_SCRIPT_PATH to a schemaVersion=1 JSON replay script');

  const appUrl = process.env.APP_URL ?? 'http://127.0.0.1:5173';
  const faultProxyUrl = process.env.FAULT_PROXY_URL ?? 'http://127.0.0.1:18080';
  const traceOut = process.env.CONFORM_TRACE_PATH ?? 'traces/web_tier2.jsonl';
  const screenshotDir = process.env.SCREENSHOT_DIR ?? 'traces/screenshots/web';
  mkdirSync(screenshotDir, { recursive: true });

  const script: CanonicalReplayScript = JSON.parse(readFileSync(scriptPath!, 'utf8'));
  expect(script.schemaVersion).toBe(1);

  await faultControl(faultProxyUrl, '/__fault/reset', {});
  await faultControl(faultProxyUrl, '/__fault/hold', { method: 'POST', pathPrefix: '/api/cart' });

  const trace: unknown[] = [];
  const runtimeErrors: string[] = [];

  const context = await browser.newContext();
  await context.exposeFunction('__conformPush', (obs: unknown) => {
    trace.push(obs);
  });

  async function openTab(tabId: string): Promise<Page> {
    const page = await context.newPage();
    await page.addInitScript((id) => {
      (window as Record<string, unknown>).__CONFORM_ENABLED__ = true;
      (window as Record<string, unknown>).__CONFORM_TAB_ID__ = id;
    }, tabId);
    page.on('pageerror', (err) => runtimeErrors.push(`[${tabId}] pageerror: ${err.message}`));
    page.on('console', (msg) => {
      if (msg.type() === 'error') runtimeErrors.push(`[${tabId}] console.error: ${msg.text()}`);
    });
    await page.goto(appUrl);
    return page;
  }

  const tabs: Record<string, Page> = {
    t1: await openTab('t1'),
    t2: await openTab('t2'),
  };

  for (const s of script.steps) {
    const tabId = s.params[0] ?? 't1';
    const page = tabs[tabId];

    switch (s.action) {
      case 'UserEdit':
        await page.getByTestId('add-item-btn').click();
        break;
      case 'DeliverResponse': {
        // Release the requested epoch/index deterministically via fault_proxy!
        const epoch = Number(s.params[1] ?? 1);
        await faultControl(faultProxyUrl, '/__fault/release-next', {
          index: 0,
          status: 200,
          body: { version: epoch },
        });
        break;
      }
      case 'BroadcastSync':
        // Allow BroadcastChannel microtask delivery across tabs
        await page.waitForTimeout(50);
        break;
      case 'GoOffline':
        await context.setOffline(true);
        break;
      case 'GoOnline':
        await context.setOffline(false);
        break;
      case 'ReloadTab':
        await page.reload();
        break;
      default:
        // NEVER silently ignore unknown TLA+ actions!
        throw new Error(`Unmapped canonical action at step ${s.step}: ${s.raw}`);
    }

    if (runtimeErrors.length > 0) {
      await page.screenshot({ path: `${screenshotDir}/fail_step_${s.step}_${s.action}.png`, fullPage: true });
    }
    expect(runtimeErrors, `Runtime error after step ${s.step} (${s.raw})`).toEqual([]);
  }

  // Capture final visual proof screenshots of both tabs for design/layout inspection:
  await tabs.t1.screenshot({ path: `${screenshotDir}/final_t1.png`, fullPage: true });
  await tabs.t2.screenshot({ path: `${screenshotDir}/final_t2.png`, fullPage: true });

  mkdirSync(dirname(traceOut), { recursive: true });
  writeFileSync(traceOut, trace.map((o) => JSON.stringify(o)).join('\n') + '\n', 'utf8');
  await context.close();
});
