/** Demo agents shown in the phone screens. Invented names; no real projects. */

export type AgentStatus = 'needs' | 'working' | 'done' | 'idle';

export interface DemoAgent {
  name: string;
  /** Space / tab label from Herdr. */
  tab: string;
  status: AgentStatus;
  /** Last assistant line from the session. */
  line: string;
  age?: string;
}

export interface StatusMeta {
  label: string;
  /** CSS colour for the group heading. */
  ink: string;
  /** CSS background for the avatar dot. */
  avatar: string;
}

export const STATUS: Record<AgentStatus, StatusMeta> = {
  needs: { label: 'Needs you', ink: 'var(--c-amber-ink)', avatar: 'var(--grad-amber)' },
  working: { label: 'Working', ink: 'var(--c-blue-ink)', avatar: 'var(--grad-blue)' },
  done: { label: 'Done', ink: 'var(--c-green-ink)', avatar: 'var(--grad-green)' },
  idle: { label: 'Idle', ink: 'var(--c-ink-3)', avatar: 'var(--grad-violet)' },
};

export const STATUS_ORDER: AgentStatus[] = ['needs', 'working', 'done', 'idle'];

export const DEMO_MAC = 'studio-mac';

export const demoAgents: DemoAgent[] = [
  { name: 'ledger-api', tab: 'migrations', status: 'needs', line: 'Wants to run npm run migrate', age: '1m' },
  { name: 'tidepool', tab: 'main', status: 'working', line: 'Running tests · 41 passed so far', age: '4m' },
  { name: 'docs-site', tab: 'guides', status: 'working', line: 'Writing the install guide', age: '12m' },
  { name: 'pixel-ci', tab: 'release', status: 'done', line: 'Opened PR #212 · CI passing', age: '20m' },
  { name: 'sketchbook', tab: 'main', status: 'idle', line: 'Waiting for your next message' },
  { name: 'atlas-cli', tab: 'main', status: 'idle', line: 'Waiting for your next message' },
];

export const agentsByStatus = (status: AgentStatus): DemoAgent[] =>
  demoAgents.filter((a) => a.status === status);
