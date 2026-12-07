import { SITE } from '../config';

/** Copy for the four main feature sections. Source of truth: the v1 spec. */

export interface Feature {
  id: string;
  eyebrow: string;
  title: string;
  body: string;
  points: string[];
  /** Accent used for the eyebrow dot. */
  accent: 'amber' | 'blue' | 'green' | 'violet';
}

export const features = {
  agents: {
    id: 'agents',
    eyebrow: 'Agents',
    title: 'Who needs you, who’s busy, who’s done.',
    body: 'Every Claude Code agent in Herdr, sorted into Needs you, Working, Done and Idle. Each row shows its space and tab, the agent’s last line, and how long ago it happened.',
    points: [
      'Agents that finished since you last looked stay in Done until you read them.',
      'A banner slides in while the app is open when an agent gets blocked or finishes.',
      'Shell panes stay out of the list. You’ll find them under Spaces.',
    ],
    accent: 'amber',
  },
  chat: {
    id: 'chat',
    eyebrow: 'Chat',
    title: 'Read the session like a conversation. No terminal needed.',
    body: `${SITE.name} reads Claude Code’s own session file and lays it out as a chat: your messages, Claude’s replies in Markdown, thinking folded away, and each tool call collapsed into one row. Edits open into a diff.`,
    points: [
      'A status strip shows the model, context used, and the git branch and pull request.',
      'Reply with text, paste, on-device dictation, photos or a quick camera shot.',
      'Stop an agent mid-turn with one tap.',
    ],
    accent: 'blue',
  },
  approve: {
    id: 'approve',
    eyebrow: 'Approve',
    title: 'Say yes from the coffee line.',
    body: `When an agent stops to ask permission, ${SITE.name} shows what it wants to do: the tool, the file or command, and a preview of the diff. Then you answer the same three ways you would at the desk.`,
    points: [
      'Three answers, the same as Claude Code’s own prompt: Yes, Yes and don’t ask again, or No.',
      `Before your tap is sent, ${SITE.name} checks the agent is still waiting on that same request. If anything changed, the sheet refreshes instead.`,
      `If a prompt can’t be read, you only get Deny and Open chat. ${SITE.name} won’t approve something you can’t see.`,
    ],
    accent: 'amber',
  },
  changes: {
    id: 'changes',
    eyebrow: 'Files and changes',
    title: 'Review the work. Then ship it.',
    body: 'Each space opens onto its git worktree. Browse files with Markdown rendered and code highlighted, read every uncommitted diff, and point Claude at a file or a hunk with a note.',
    points: [
      'Discard, commit, or push and open a pull request with gh.',
      'Every write shows a confirm sheet listing the exact files first.',
      'Write actions are locked while an agent in that worktree is still working.',
    ],
    accent: 'green',
  },
} satisfies Record<string, Feature>;

export interface Extra {
  title: string;
  body: string;
  art: 'panes' | 'shell' | 'photos' | 'backgrounds';
}

export const extras: Extra[] = [
  {
    title: 'Spaces, as split on your Mac',
    body: 'Every Herdr space and tab, drawn as a map of its pane splits. Tap an agent pane to open its chat.',
    art: 'panes',
  },
  {
    title: 'Shell panes too',
    body: 'Dev servers and test watchers get a card with their command, status and last line, plus Stop and Restart.',
    art: 'shell',
  },
  {
    title: 'Show, don’t type',
    body: `Attach a screenshot or a photo of the whiteboard. ${SITE.name} compresses it and adds its path to your message.`,
    art: 'photos',
  },
  {
    title: 'Black by default',
    body: 'Pure #000 behind Liquid Glass, kind to OLED at night. Aurora, Ocean, Ember and Plain if you want colour.',
    art: 'backgrounds',
  },
];

export const promises = [
  { title: 'Native SwiftUI', detail: 'Liquid Glass on pitch black', accent: 'amber' },
  { title: 'Plain SSH', detail: 'over your own tailnet', accent: 'blue' },
  { title: 'Nothing to install', detail: 'on the Mac besides Herdr', accent: 'green' },
  { title: 'No account', detail: 'no server, no analytics', accent: 'violet' },
] as const;
