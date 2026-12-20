// The "Where your mail text goes" list reads the stored settings, and a chosen
// on-device lane never resolves to OpenAI, stored key or not.
import { describe, it, expect, vi, beforeEach } from 'vitest';

const store = { lane: 'auto', secrets: {} };
vi.mock('../ai/lanePrefs', async (orig) => ({ ...(await orig()), getNluLane: () => store.lane }));
vi.mock('../secretStore', () => ({ getSecret: async (name) => store.secrets[name] || null }));
vi.mock('../mcp', () => ({ getMcpInfo: async () => ({ enabled: store.mcp }) }));
vi.mock('../localAgents', () => ({ detectLocalAgents: async () => store.agents }));

import { loadMailRecipients } from '../mailRecipients';
import { resolveGeneration } from '../ai/lanePrefs';

const on = async () => Object.fromEntries((await loadMailRecipients()).map(r => [r.key, r.on]));

beforeEach(() => Object.assign(store, { lane: 'auto', secrets: {}, mcp: false, agents: [] }));

describe('mail recipients', () => {
  it('keeps a chosen on-device lane on the device with a key stored', () => {
    expect(resolveGeneration('native', true)).toBe('apple');
    expect(resolveGeneration('free', true)).toBe('apple');
    expect(resolveGeneration('openai', false)).toBe('openai');
    expect(resolveGeneration('auto', true)).toBe('openai');
    expect(resolveGeneration('auto', false)).toBe('apple');
  });

  it('shows everything off but the device on a fresh install', async () => {
    expect(await on()).toEqual({ device: true, openai: false, jev: false, mcp: false, cli: false });
  });

  it('follows the lane, the keys, the MCP switch and the enabled agents', async () => {
    Object.assign(store, {
      lane: 'free',
      secrets: { openai_api_key: 'k', typesafe_api_key: 'k' },
      mcp: true,
      agents: [{ display_name: 'Lantern', enabled: true }, { display_name: 'Shipyard', enabled: false }],
    });
    expect(await on()).toEqual({ device: true, openai: false, jev: true, mcp: true, cli: true });
    store.lane = 'openai';
    const rows = await loadMailRecipients();
    expect(rows.find(r => r.key === 'openai').on).toBe(true);
    expect(rows.find(r => r.key === 'cli').name).toBe('Command-line agents: Lantern');
  });
});
