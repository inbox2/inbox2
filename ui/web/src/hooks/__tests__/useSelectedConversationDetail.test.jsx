// @vitest-environment jsdom
import { describe, it, expect, vi } from 'vitest';
import { act } from 'react';
import { createRoot } from 'react-dom/client';

vi.mock('../../lib/localFirstApi', () => ({
  default: {
    getConversation: vi.fn((org, id) => (id === 'conv_orchard'
      ? Promise.resolve({ conversation: { id, subject: 'Orchard' } })
      : Promise.reject(new Error('404')))),
  },
}));
vi.mock('../../lib/sync-manager', () => ({ default: { on: () => () => {} } }));

import useSelectedConversationDetail from '../useSelectedConversationDetail';

describe('useSelectedConversationDetail', () => {
  it('shows no thread when the newly selected one fails to load', async () => {
    const conversations = ['conv_orchard', 'conv_shipyard'].map(id => ({ id, accountKey: 'org', providerType: 'inbox2' }));
    let shown = null;
    const setSelectedConv = (v) => { shown = typeof v === 'function' ? v(shown) : v; };
    function Probe({ selectedId }) {
      useSelectedConversationDetail({ selectedId, conversations, setSelectedConv, setEnrichingKeys: () => {} });
      return null;
    }
    globalThis.IS_REACT_ACT_ENVIRONMENT = true;
    const root = createRoot(document.createElement('div'));
    await act(async () => { root.render(<Probe selectedId="conv_orchard" />); });
    expect(shown?.subject).toBe('Orchard');
    await act(async () => { root.render(<Probe selectedId="conv_shipyard" />); });
    expect(shown).toBeNull();
  });
});
