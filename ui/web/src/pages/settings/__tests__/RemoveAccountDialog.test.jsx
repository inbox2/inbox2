// @vitest-environment jsdom
//
// Removing a Google account: the revoke at Google runs before the removal (the
// removal deletes the token the revoke needs), and only when the box is ticked.
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { createElement, act } from 'react';
import { createRoot } from 'react-dom/client';

const invokeMock = vi.fn();
vi.mock('@tauri-apps/api/core', () => ({ invoke: (...a) => invokeMock(...a) }));

import RemoveAccountDialog from '../RemoveAccountDialog';

globalThis.IS_REACT_ACT_ENVIRONMENT = true;

const gmail = { key: 'acc_orchard', email_address: 'post@orchard.example', provider_type: 'gmail' };
let root, host, onRemoved;

const button = (label) => [...document.querySelectorAll('button')].find(b => b.textContent === label);
const checkbox = () => document.querySelector('input[type="checkbox"]');
const click = (el) => act(async () => { el.click(); });

function render(account) {
  act(() => root.render(createElement(RemoveAccountDialog, { account, onRemoved, onCancel: () => {} })));
}

beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  onRemoved = vi.fn();
  invokeMock.mockReset();
  invokeMock.mockResolvedValue({ status: 'revoked' });
});

afterEach(() => {
  act(() => root.unmount());
  host.remove();
});

describe('RemoveAccountDialog', () => {
  it('removes without a revoke while the box is not ticked', async () => {
    render(gmail);
    expect(checkbox().checked).toBe(false);
    await click(button('Remove account'));
    expect(invokeMock.mock.calls.map(c => c[0])).toEqual(['remove_external_account']);
    expect(onRemoved).toHaveBeenCalledWith('acc_orchard');
  });

  it('revokes before it removes when the box is ticked', async () => {
    render(gmail);
    await click(checkbox());
    await click(button('Remove account'));
    expect(invokeMock.mock.calls).toEqual([
      ['revoke_account_grant', { accountKey: 'acc_orchard' }],
      ['remove_external_account', { accountKey: 'acc_orchard' }],
    ]);
  });

  it('keeps the account when the revoke fails, then removes on "Remove anyway"', async () => {
    invokeMock.mockRejectedValueOnce('Google did not revoke the sign-in: HTTP 500');
    render(gmail);
    await click(checkbox());
    await click(button('Remove account'));
    expect(invokeMock).toHaveBeenCalledTimes(1);
    expect(onRemoved).not.toHaveBeenCalled();

    await click(button('Remove anyway'));
    expect(invokeMock.mock.calls.map(c => c[0])).toEqual(['revoke_account_grant', 'remove_external_account']);
    expect(onRemoved).toHaveBeenCalledWith('acc_orchard');
  });

  it('offers no revoke for a mailbox that is not Google', () => {
    render({ key: 'acc_lantern', email_address: 'post@lantern.example', provider_type: 'imap' });
    expect(checkbox()).toBeNull();
  });
});
