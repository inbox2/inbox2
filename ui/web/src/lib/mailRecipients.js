// "Where your mail text goes" (Settings, On-device AI): the recipients and their
// state, read from the stored settings so the list cannot drift from the app.
import { getNluLane, resolveGeneration } from './ai/lanePrefs';
import { getSecret } from './secretStore';
import { getMcpInfo } from './mcp';
import { detectLocalAgents } from './localAgents';

/** Each recipient of mail text and whether it is on, from the stored settings. */
export async function loadMailRecipients() {
  const [openaiKey, jevKey, mcp, agents] = await Promise.all([
    getSecret('openai_api_key').catch(() => null),
    getSecret('typesafe_api_key').catch(() => null),
    getMcpInfo().catch(() => null),
    detectLocalAgents().catch(() => []),
  ]);
  const openai = resolveGeneration(getNluLane(), !!openaiKey) === 'openai';
  const cliAgents = (agents || []).filter(a => a.enabled).map(a => a.display_name);
  return [
    { key: 'device', name: 'Models on this device', on: !openai,
      sent: 'Nothing leaves this device.' },
    { key: 'openai', name: 'OpenAI', on: openai,
      sent: 'Mail text for summaries, drafts and Lore, with your key.' },
    // The limits are TRIAGE_THREAD_MESSAGES and TRIAGE_BODY_CHARS in the core (sync/store/ai_triage.rs).
    { key: 'jev', name: 'Jev by TypeSafe', on: !!jevKey,
      sent: 'The subject and up to 8 messages of a thread, 1,500 characters each.' },
    { key: 'mcp', name: 'Apps you connect as agents', on: !!mcp?.enabled,
      sent: 'The mail an app asks for, within the access you give it.' },
    { key: 'cli', name: cliAgents.length ? `Command-line agents: ${cliAgents.join(', ')}` : 'Command-line agents', on: cliAgents.length > 0,
      sent: 'Each message that one of your rules hands to an agent.' },
  ];
}
