// @vitest-environment jsdom
//
// The cable socket: no credential in its URL. A bearer client sends a one-time
// ticket as a subprotocol, a new one on each open; a cookie client sends none.
import { describe, it, expect, vi, beforeEach } from 'vitest';
import { adapters } from '@rails/actioncable';

let token;
const post = vi.fn();
vi.mock('../api', () => ({ default: { getToken: () => Promise.resolve(token), post: (...a) => post(...a) } }));
vi.mock('../log', () => ({ default: { info: () => {}, warn: () => {}, debug: () => {} } }));
vi.mock('../apiOrigin', () => ({ cableOrigin: () => ({ protocol: 'wss:', host: 'api.lantern.example' }) }));

const sockets = [];
adapters.WebSocket = class {
  constructor(url, protocols) { sockets.push({ url, protocols }); this.readyState = 3; }
  close() {}
};

const tick = () => new Promise(r => setTimeout(r, 0));

async function freshConsumer() {
  vi.resetModules();
  return (await import('../cable')).getConsumer();
}

beforeEach(() => {
  sockets.length = 0;
  post.mockReset();
  let n = 0;
  post.mockImplementation(() => Promise.resolve({ ticket: `tkt${++n}`, expires_in: 60 }));
});

describe('cable ticket', () => {
  it('sends a new ticket as a subprotocol on every open, and nothing in the URL', async () => {
    token = 'ink_secret_bearer';
    const consumer = await freshConsumer();
    consumer.connect();
    await tick();
    consumer.connection.reopen(); // what the monitor does after a drop
    await tick();
    consumer.disconnect();

    expect(post.mock.calls).toEqual([['/cable-tickets'], ['/cable-tickets']]);
    expect(sockets.map(s => s.protocols.at(-1))).toEqual(['inbox2-ticket.tkt1', 'inbox2-ticket.tkt2']);
    for (const s of sockets) {
      expect(s.url).toBe('wss://api.lantern.example/cable');
      expect(s.protocols[0]).toBe('actioncable-v1-json');
      expect(JSON.stringify(s)).not.toContain(token);
    }
  });

  it('asks for no ticket on a cookie session', async () => {
    token = null;
    const consumer = await freshConsumer();
    consumer.connect();
    await tick();
    consumer.disconnect();

    expect(post).not.toHaveBeenCalled();
    expect(sockets).toEqual([{ url: 'wss://api.lantern.example/cable', protocols: ['actioncable-v1-json', 'actioncable-unsupported'] }]);
  });
});
