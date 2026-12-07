import { SITE } from '../config';

export interface FaqEntry {
  question: string;
  answer: string;
}

export const faq: FaqEntry[] = [
  {
    question: `Is ${SITE.name} made by the Herdr team?`,
    answer: `No. ${SITE.name} is an independent, unofficial companion app. It uses the command-line client that ships with Herdr and doesn’t change how Herdr works.`,
  },
  {
    question: 'Do I have to install anything on my Mac?',
    answer: `Only Herdr, which you already have. ${SITE.name} connects with the SSH server built into macOS. An optional status line hook adds rate limits and cost to the chat’s status strip; ${SITE.name} shows you the change before installing it and keeps your own status line command.`,
  },
  {
    question: 'Does anything go through a server?',
    answer: `No. The connection runs straight from your iPhone to your Mac over SSH, carried by your tailnet. ${SITE.name} has no backend, no accounts and no analytics.`,
  },
  {
    question: 'Will it notify me when the app is closed?',
    answer: `Not in the first version. That needs a push service and a helper on the Mac, and ${SITE.name} starts without either. While the app is open you get a banner when an agent needs you or finishes, and Siri can tell you what’s waiting at any time.`,
  },
  {
    question: 'Which agents does it support?',
    answer: 'Claude Code agents running in Herdr. Other agents may come later.',
  },
  {
    question: 'When can I try it?',
    answer: `${SITE.name} is in development. A TestFlight beta is coming soon, and the App Store comes after that.`,
  },
];
