import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { SECURITY_EVENT_LABELS, deviceText } from '../securityEvents';

// The kinds come from the server's own list, so a kind added there without a
// label here fails this test.
const model = readFileSync(fileURLToPath(new URL('../../../../../api/app/models/security_event.rb', import.meta.url)), 'utf8');
const KINDS = model.match(/KINDS = %w\[([^\]]+)\]/)[1].trim().split(/\s+/);

describe('security event labels', () => {
  it('has a plain label for every kind the server records, and no others', () => {
    expect(KINDS).toHaveLength(19);
    expect(Object.keys(SECURITY_EVENT_LABELS).sort()).toEqual([...KINDS].sort());
    for (const kind of KINDS) expect(SECURITY_EVENT_LABELS[kind]).not.toMatch(/_|^$/);
  });

  it('reads a short device text from the user agent', () => {
    expect(deviceText('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36')).toBe('Chrome on macOS');
    expect(deviceText('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Mobile/15E148 Safari/604.1')).toBe('Safari on iPhone');
    expect(deviceText('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36 Edg/131.0')).toBe('Edge on Windows');
    expect(deviceText(null)).toBe('Unknown device');
  });
});
