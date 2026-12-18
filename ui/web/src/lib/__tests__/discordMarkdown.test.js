// @vitest-environment jsdom
import { describe, it, expect } from 'vitest';
import { discordHtml } from '../discordMarkdown';

describe('discordHtml', () => {
  it('renders code blocks, formatting and Discord tokens, and keeps typed HTML as text', () => {
    const html = discordHtml('<@Pim de Boer> <@123> **Done** `x`\n```sql\nSELECT 1 < 2;\n```\n<#10> <:party:42> ![x](https://tracker.example/p.png) <script>alert(1)</script>', new Map([['10', 'general']]));
    expect(html).toContain('<a href="#discord-search=Pim%20de%20Boer">@Pim de Boer</a>');
    expect(html).toContain('@someone');
    expect(html).toContain('<strong>Done</strong>');
    expect(html).toContain('<code>x</code>');
    expect(html).toMatch(/<pre><code[^>]*>SELECT 1 &lt; 2;/);
    expect(html).toContain('#general');
    expect(html).toContain('src="https://cdn.discordapp.com/emojis/42.png?size=32"');
    expect(html).not.toContain('tracker.example/p.png"');
    expect(html).not.toContain('<script>');
    expect(html).toContain('&lt;script&gt;');
  });
});
