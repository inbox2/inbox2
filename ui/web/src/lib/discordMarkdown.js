// Discord message text → sanitized HTML for a chat bubble: Discord's markdown
// (code blocks, inline code, bold, italic, strike, quotes, lists, links) plus
// its own tokens: custom emoji, channel links, timestamps and mentions. A
// mention arrives as `<@Name>` (discord.rs resolves the id when storing) and
// becomes a link the Discord tab turns into a search for that person.
import { Marked } from 'marked';
import DOMPurify from 'dompurify';

const escape = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

const EMOJI = 'https://cdn.discordapp.com/emojis/';

// HTML typed into a message is text in Discord, so it is text here. So is image
// syntax: the only pictures a message may load are Discord's own emoji (a
// message must not make the app fetch an address of the sender's choosing).
const md = new Marked({
  gfm: true,
  breaks: true,
  renderer: {
    html: ({ text }) => escape(text),
    image: ({ href, text, raw }) => (href.startsWith(EMOJI) ? `<img src="${escape(href)}" alt="${escape(text)}">` : escape(raw)),
  },
});

const ALLOWED = {
  ALLOWED_TAGS: ['p', 'br', 'strong', 'em', 'del', 'code', 'pre', 'blockquote', 'a', 'ul', 'ol', 'li', 'img', 'h1', 'h2', 'h3'],
  ALLOWED_ATTR: ['href', 'src', 'alt', 'title'],
};

/** The href of a mention: the page opens a search for the name after it. */
export const MENTION_HREF = '#discord-search=';

/** `channelNames`: Map of channel id → name, for `<#id>` links. */
export function discordHtml(text, channelNames) {
  if (!text) return '';
  const source = text
    .replace(/<a?:(\w+):(\d+)>/g, (_, name, id) => `![:${name}:](${EMOJI}${id}.png?size=32)`)
    .replace(/<@!?(\d+)>/g, '@someone')
    .replace(/<@([^<>\n]+)>/g, (_, name) => `[@${name.replace(/[[\]]/g, '')}](${MENTION_HREF}${encodeURIComponent(name)})`)
    .replace(/<#(\d+)>/g, (_, id) => `#${channelNames?.get(id) || 'channel'}`)
    .replace(/<t:(\d+)(?::\w)?>/g, (_, unix) => new Date(Number(unix) * 1000).toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' }));
  return `<div class="discord-md">${DOMPurify.sanitize(md.parse(source), ALLOWED)}</div>`;
}
