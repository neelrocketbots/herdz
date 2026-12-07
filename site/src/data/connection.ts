import { SITE } from '../config';

/** Siri phrases. Wording follows the spec's App Intents table. */
export interface VoiceCommand {
  phrase: string;
  does: string;
}

export const voiceCommands: VoiceCommand[] = [
  {
    phrase: `What’s waiting in ${SITE.name}?`,
    does: 'Reads out the agents that need you and what they’re asking, then the ones that finished.',
  },
  {
    phrase: `Approve ledger-api in ${SITE.name}.`,
    does: 'Reads the pending request aloud, asks you to confirm, then says yes.',
  },
  {
    phrase: `Deny ledger-api in ${SITE.name}.`,
    does: 'Confirms, then turns the request down.',
  },
  {
    phrase: `Tell tidepool in ${SITE.name} to run the tests.`,
    does: 'Confirms, then sends the message to that agent.',
  },
];

/** "How it connects" trust cards. */
export interface TrustPoint {
  title: string;
  body: string;
}

export const trustPoints: TrustPoint[] = [
  {
    title: 'Nothing extra on the Mac',
    body: 'No helper, no daemon, nothing else to update. Turn on Remote Login and keep Herdr running. That’s the whole setup on the desk side.',
  },
  {
    title: 'A key that can’t leave the phone',
    body: `${SITE.name} makes its SSH key inside the Secure Enclave, where it can’t be exported. Add it once with your Mac password (never stored) or one pasted command.`,
  },
  {
    title: 'No cloud, no account',
    body: `Traffic goes straight from phone to Mac. There’s no ${SITE.name} server, no sign-up, no analytics and no crash reporting.`,
  },
  {
    title: 'Pinned host keys',
    body: `Your Mac’s fingerprint is saved on first connect. If it ever changes, ${SITE.name} stops and shows you both before going any further.`,
  },
  {
    title: 'Errors that say what to fix',
    body: '“Can’t reach Mac. Is Tailscale on?” “Remote Login is off.” Setup runs each step for real and tells you which one failed.',
  },
  {
    title: 'More than one Mac',
    body: 'Save several Macs and switch between them in Settings. One is connected at a time.',
  },
];

export const requirements: string[] = [
  `An iPhone on ${SITE.platform}`,
  'A Mac running Herdr, with Claude Code agents in it',
  'Remote Login turned on in the Mac’s sharing settings',
  'Tailscale on both the phone and the Mac',
];

export const notInV1: string[] = [
  `Alerts while the app is closed. Banners show only while ${SITE.name} is open.`,
  'Agents other than Claude Code',
  'Android, iPad and Mac versions',
  'Creating or closing spaces and tabs',
  `A terminal view. ${SITE.name} is chat first, on purpose.`,
];
