// @vitest-environment jsdom
import { describe, it, expect } from 'vitest';
import { processBody } from '../src/index.js';

describe('processBody', () => {
  it('unwraps a <pre>-wrapped HTML document (the iOS/Android path)', () => {
    const html = '<pre><!DOCTYPE html><table><tr><td>Hello</td></tr></table></pre>';
    const out = processBody(html, { block: false });
    expect(out.html).not.toContain('<pre');
    expect(out.html).toContain('<table');
  });

  it('still blocks remote content and reports the count', () => {
    const out = processBody('<img src="https://t.example/x.gif">');
    expect(out.blockedCount).toBeGreaterThan(0);
    // The live src is neutralized to the data: placeholder; the original is
    // stashed on data-blocked-src for the host to restore.
    expect(out.html).toContain('data-blocked-src="https://t.example/x.gif"');
    expect(out.html).toContain('src="data:image/gif;base64,');
  });

  it('leaves a genuine preformatted code block alone', () => {
    const out = processBody('<pre>const a = 1;\nconst b = 2;</pre>', { block: false });
    expect(out.html).toContain('<pre');
  });

  // The native readers have no DOMPurify: processBody is their only sanitizer.
  it.each([
    ['meta refresh', '<meta http-equiv="refresh" content="0;url=https://lantern.example/">'],
    ['form', '<form action="https://lantern.example/p" method="post"><input name="a"><button>Go</button></form>'],
    ['base', '<base href="https://lantern.example/">'],
    ['script', '<script>window.x = 1</script>'],
    ['iframe', '<iframe src="https://lantern.example/"></iframe>'],
    ['object', '<object data="https://lantern.example/x.swf"></object>'],
    ['embed', '<embed src="https://lantern.example/x.swf">'],
    ['link', '<link rel="stylesheet" href="https://lantern.example/a.css">'],
  ])('removes %s', (tag, vector) => {
    const out = processBody(`<p>Hello</p>${vector}<p>Bye</p>`, { block: false });
    expect(out.html).not.toContain('lantern.example');
    expect(out.html.toLowerCase()).not.toContain(`<${tag.split(' ')[0]}`);
    expect(out.html).toContain('Hello');
    expect(out.html).toContain('Bye');
  });

  it('removes event handlers, javascript: URLs and request attributes, keeps the element', () => {
    const out = processBody(
      '<a href="java\nscript:alert(1)" onclick="x()" ping="https://lantern.example/p">Open</a>'
      + '<img src="data:image/gif;base64,AA==" onerror="x()" ONLOAD="x()">'
      + '<a href="https://orchard.example/ok">Fine</a>',
      { block: false },
    );
    expect(out.html).not.toMatch(/onclick|onerror|onload|script:|ping=/i);
    expect(out.html).toContain('>Open</a>');
    expect(out.html).toContain('href="https://orchard.example/ok"');
  });

  it('keeps a legacy background attribute for the image proxy', () => {
    const out = processBody('<table background="https://orchard.example/bg.png"><tr><td>x</td></tr></table>');
    expect(out.html).toContain('data-blocked-bg="https://orchard.example/bg.png"');
  });
});
