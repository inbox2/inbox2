// @vitest-environment jsdom
//
// Managing a Google account's calendars from the sidebar: who gets which
// action, and what a grant without the calendar scope leads to.
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { createElement, act } from 'react';
import { createRoot } from 'react-dom/client';

const invokeMock = vi.fn();
vi.mock('@tauri-apps/api/core', () => ({ invoke: (...a) => invokeMock(...a) }));

import { CalendarRowMenu, CalendarTaskDialog } from '../CalendarManage';
import { TASK } from '../../../lib/calendarManage';
import CalendarSidebar from '../CalendarSidebar';
import useCalendarStore from '../../../stores/calendarStore';

globalThis.IS_REACT_ACT_ENVIRONMENT = true;

const own = { id: 'cal_1', _providerId: 'orchard-team', name: 'Orchard team', is_owned: true, is_primary: false };
let root, host;

const button = (label) => [...document.querySelectorAll('button')].find(b => b.textContent === label);
const labelled = (label) => document.querySelector(`button[aria-label="${label}"]`);
const click = (el) => act(async () => { el.click(); });
const render = (el) => act(() => root.render(el));
// The provider bridge is a lazy import, so a call lands a few ticks on.
async function until(found) {
  for (let i = 0; i < 50 && !found(); i++) await act(() => new Promise(r => setTimeout(r, 20)));
}

async function menuOf(cal) {
  render(createElement(CalendarRowMenu, { cal, onTask: () => {}, onHide: () => {}, onUnsubscribe: () => {} }));
  await click(labelled(`Manage ${cal.name}`));
  return ['Rename', 'Change colour', 'Hide', 'Delete', 'Unsubscribe'].filter(button);
}

beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  invokeMock.mockReset();
});

afterEach(() => {
  act(() => root.unmount());
  host.remove();
  delete window.__TAURI_INTERNALS__;
});

describe('calendar management', () => {
  it('gives the owner Rename and Delete, and someone else Unsubscribe', async () => {
    expect(await menuOf(own)).toEqual(['Rename', 'Change colour', 'Hide', 'Delete']);
    await click(labelled('Manage Orchard team'));
    expect(await menuOf({ ...own, name: 'Lantern', is_owned: false })).toEqual(['Change colour', 'Hide', 'Unsubscribe']);
  });

  it('offers no Delete for the main calendar', async () => {
    expect(await menuOf({ ...own, is_primary: true })).toEqual(['Rename', 'Change colour', 'Hide']);
  });

  it('asks for a reconnect when the grant lacks the calendar scope', async () => {
    invokeMock.mockRejectedValue('insufficient_scope: Reconnect this account.');
    const onReconnect = vi.fn();
    const onClose = vi.fn();
    render(createElement(CalendarTaskDialog, {
      task: { kind: TASK.DELETE, accountKey: 'acc_orchard', cal: own }, onClose, onReconnect,
    }));
    await click(button('Delete calendar'));
    await until(() => button('Reconnect'));
    expect(invokeMock).toHaveBeenCalledWith('calendar_delete', { accountKey: 'acc_orchard', calendarProviderId: 'orchard-team' });
    expect(document.body.textContent).toContain('Reconnect this Google account to manage its calendars.');
    expect(onClose).not.toHaveBeenCalled();
    await click(button('Reconnect'));
    expect(onReconnect).toHaveBeenCalledWith('acc_orchard');
  });

  it('shows the controls for a Google account on the desktop only', () => {
    const accounts = [
      { key: 'acc_orchard', email_address: 'post@orchard.example', provider_type: 'gmail' },
      { key: 'acc_lantern', email_address: 'post@lantern.example', provider_type: 'microsoft' },
    ];
    const cal = (id, accountKey, more) => ({ id, name: id, color: '#7EB0F7', is_visible: true, is_owned: true, _source: 'local', _accountKey: accountKey, ...more });
    act(() => useCalendarStore.getState().setCalendars([
      cal('Work', 'acc_orchard'), cal('Old', 'acc_orchard', { is_visible: false, hidden: true }), cal('Office', 'acc_lantern'),
    ]));

    render(createElement(CalendarSidebar, { accounts }));
    expect(labelled('Manage Work')).toBeNull();

    window.__TAURI_INTERNALS__ = {};
    render(createElement(CalendarSidebar, { accounts: [...accounts] }));
    expect(labelled('Manage Work')).not.toBeNull();
    expect(labelled('Manage Office')).toBeNull();
    expect(button('Hidden (1)')).toBeTruthy();
  });
});
