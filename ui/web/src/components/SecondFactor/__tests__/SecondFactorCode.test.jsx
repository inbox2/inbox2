// @vitest-environment jsdom
//
// The code step of a sign-in: the 6-digit code, a recovery code instead, and
// what a person reads when the server refuses it.
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { createElement, act } from 'react';
import { createRoot } from 'react-dom/client';
import SecondFactorCode from '../SecondFactorCode';

globalThis.IS_REACT_ACT_ENVIRONMENT = true;

let root, host, onVerify;
const button = (label) => [...document.querySelectorAll('button')].find((b) => b.textContent.trim() === label);
const click = (el) => act(async () => { el.click(); });
const type = (value) => act(() => {
  const input = document.querySelector('input');
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value);
  input.dispatchEvent(new Event('input', { bubbles: true }));
});
const refusal = (message, status) => Object.assign(new Error(message), { status });
const mount = (props = {}) => act(() => root.render(createElement(SecondFactorCode, { onVerify, ...props })));

beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  onVerify = vi.fn(() => Promise.resolve());
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
});

describe('SecondFactorCode', () => {
  it('sends the 6-digit code without its spaces', async () => {
    mount();
    type('123 456');
    await click(button('Continue'));
    expect(onVerify).toHaveBeenCalledWith({ code: '123456' });
  });

  it('sends a recovery code after "Use a recovery code"', async () => {
    mount();
    await click(button('Use a recovery code'));
    type('lantern-7f3k-orchard');
    await click(button('Continue'));
    expect(onVerify).toHaveBeenCalledWith({ recovery_code: 'lantern-7f3k-orchard' });
  });

  it('says a wrong code is wrong and lets the person try again', async () => {
    onVerify.mockRejectedValue(refusal('Invalid code', 422));
    mount();
    type('000000');
    await click(button('Continue'));
    expect(document.querySelector('[role="alert"]').textContent).toBe('That code is not right. Try again.');
    expect(button('Continue').disabled).toBe(false);
  });

  it('shows the server message after too many tries', async () => {
    onVerify.mockRejectedValue(refusal('Too many wrong codes. Try again in a few minutes.', 429));
    mount();
    type('000000');
    await click(button('Continue'));
    expect(document.querySelector('[role="alert"]').textContent).toBe('Too many wrong codes. Try again in a few minutes.');
  });

  it('offers the passkey only when one can be used, and starts on recovery codes without an authenticator app', async () => {
    mount({ totp: false });
    expect(button('Use a passkey')).toBeUndefined();
    expect(button('Use a recovery code')).toBeUndefined();
    expect(document.querySelector('label').textContent).toContain('Recovery code');
    const onPasskey = vi.fn();
    mount({ onPasskey });
    await click(button('Use a passkey'));
    expect(onPasskey).toHaveBeenCalled();
  });
});
