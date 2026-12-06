import { describe, it, expect, vi } from 'vitest';

vi.mock('../api', () => ({ default: {} }));
const { sortByOrder, orderAfterDrag, withStableIds } = await import('../accountOrderPref');

const domA = { key: 'dom_a', provider_type: 'inbox2' };
const domB = { key: 'dom_b', provider_type: 'inbox2' };
const mailbox = { key: 'acc_local1', email_address: 'Mira@Orchard.test', provider_type: 'gmail' };
const accounts = [domA, domB, mailbox];

describe('channel order', () => {
  it('sorts by the saved ids and matches a mailbox by its address', () => {
    expect(sortByOrder(accounts, ['gmail:mira@orchard.test', 'dom_b']).map(a => a.key)).toEqual(['acc_local1', 'dom_b', 'dom_a']);
    expect(sortByOrder(accounts, [])).toBe(accounts);
  });

  it('still reads an order saved with this device\'s account keys', () => {
    expect(sortByOrder(accounts, ['acc_local1', 'dom_a']).map(a => a.key)).toEqual(['acc_local1', 'dom_a', 'dom_b']);
  });

  it('saves a drag as stable ids and keeps another device\'s channels at the end', () => {
    expect(orderAfterDrag(['dom_a', 'acc_local1', 'dom_b'], accounts, ['dom_b', 'imap:tom@shipyard.test', 'dom_a']))
      .toEqual(['dom_a', 'gmail:mira@orchard.test', 'dom_b', 'imap:tom@shipyard.test']);
  });

  it('rewrites account keys to stable ids once', () => {
    const saved = ['acc_local1', 'dom_a'];
    const rewritten = withStableIds(sortByOrder(accounts, saved), saved);
    expect(rewritten).toEqual(['gmail:mira@orchard.test', 'dom_a', 'dom_b']);
    expect(withStableIds(sortByOrder(accounts, rewritten), rewritten)).toBeNull();
  });
});
