// The tray lists what the badge counts: mail in a folder whose bell is on.
import { describe, it, expect, vi } from 'vitest';

vi.mock('../tauri.js', () => ({ isTauri: () => false }));
vi.mock('../log.js', () => ({ default: { warn: () => {} } }));
vi.mock('../db.js', () => ({ getDb: async () => null }));
const getConversations = vi.fn(async () => ({ conversations: [{ id: 'conv_1', subject: 'Hello' }] }));
vi.mock('../localFirstApi.js', () => ({ default: { getConversations: (...a) => getConversations(...a) } }));

const { fetchLatestUnread } = await import('../trayData.js');

describe('fetchLatestUnread', () => {
  it('asks for the ringing threads of an MX account', async () => {
    const rows = await fetchLatestUnread([{ key: 'dom_a', domainKey: 'dom_a', orgSlug: 'orchard', provider_type: 'inbox2' }], 5);
    expect(rows.map(r => r.key)).toEqual(['conv_1']);
    expect(getConversations).toHaveBeenCalledWith('orchard', expect.objectContaining({ rings: true, folder: 'inbox', domain: 'dom_a', read: 'false' }));
  });
});
