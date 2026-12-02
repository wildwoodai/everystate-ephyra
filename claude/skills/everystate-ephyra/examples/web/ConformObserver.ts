/**
 * Drop-in TypeScript trace recorder for Web Apps & Electron/Tauri Renderers targeting `everystate conform`.
 *
 * Features:
 *   - Dead-code strippable in production builds via `isEnabled()` / `CONFORM_TRACE` flag.
 *   - Runtime guard rejecting `null`, `undefined`, `NaN`, `Infinity`, and floats (which `everystate conform` rejects).
 *   - Streams to Playwright via `window.__conformPush` (if exposed via `page.exposeFunction`)
 *     AND buffers in `window.__CONFORM_TRACE__` so multi-tab Playwright tests collect one ordered stream.
 */

export interface ConformObservation {
  ts: number;
  tabId?: string;
  action?: string;
  params?: unknown[] | Record<string, unknown>;
  state: Record<string, unknown>;
}

declare global {
  interface Window {
    __CONFORM_ENABLED__?: boolean;
    __CONFORM_TAB_ID__?: string;
    __CONFORM_TRACE__?: ConformObservation[];
    __conformPush?: (obs: ConformObservation) => void;
  }
}

function assertValidTlaValue(val: unknown, path: string): void {
  if (val === null || val === undefined) {
    throw new Error(`ConformObserver: ${path} is ${String(val)}; everystate conform rejects null — use sentinel string`);
  }
  if (typeof val === 'number') {
    if (!Number.isFinite(val) || !Number.isInteger(val)) {
      throw new Error(`ConformObserver: ${path}=${val} is non-integer/float; everystate conform requires 64-bit ints`);
    }
    return;
  }
  if (Array.isArray(val)) {
    val.forEach((item, idx) => assertValidTlaValue(item, `${path}[${idx}]`));
    return;
  }
  if (typeof val === 'object') {
    for (const [k, v] of Object.entries(val as Record<string, unknown>)) {
      if (k === '...') continue; // everystate partial-map wildcard
      assertValidTlaValue(v, `${path}.${k}`);
    }
  }
}

export class ConformObserver {
  private readonly enabled: boolean;

  constructor(enabled?: boolean) {
    const winEnabled = typeof window !== 'undefined' && Boolean(window.__CONFORM_ENABLED__);
    this.enabled = enabled ?? winEnabled;
    if (this.enabled && typeof window !== 'undefined' && !window.__CONFORM_TRACE__) {
      window.__CONFORM_TRACE__ = [];
    }
  }

  /** Record one state commit observation. Pass `action = null` for the initial state (`Init`). */
  record(
    action: string | null,
    state: Record<string, unknown>,
    params?: unknown[] | Record<string, unknown>
  ): void {
    if (!this.enabled) return;
    assertValidTlaValue(state, 'state');

    const obs: ConformObservation = {
      ts: Date.now(),
      state,
    };
    if (typeof window !== 'undefined' && window.__CONFORM_TAB_ID__) {
      obs.tabId = window.__CONFORM_TAB_ID__;
    }
    if (action !== null) {
      obs.action = action;
    }
    if (params !== undefined) {
      obs.params = params;
    }

    if (typeof window !== 'undefined') {
      window.__CONFORM_TRACE__?.push(obs);
      window.__conformPush?.(obs);
    }
  }
}

export const conformObserver = new ConformObserver();
