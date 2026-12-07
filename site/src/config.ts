/**
 * Site-wide constants. The app name and links live here only, so a rename
 * (or a real TestFlight link) is a one-line change.
 */
export const SITE = {
  name: 'Herdie',
  tagline: 'Your Claude Code agents, on your iPhone',
  description:
    'A native iPhone app for Herdr. Follow the Claude Code agents running on your Mac, approve their prompts, reply, and ship their changes, over plain SSH on your tailnet.',
  status: 'In development',
  platform: 'iOS 26',
  copyrightYear: 2026,
  links: {
    /** TODO: replace with the TestFlight / waitlist URL when it exists. */
    testflight: '#',
    herdr: 'https://herdr.dev',
    privacy: '/privacy/',
    home: '/',
  },
} as const;

export const NAV = [
  { label: 'Features', href: '/#features' },
  { label: 'Siri', href: '/#siri' },
  { label: 'Privacy', href: '/#connection' },
  { label: 'FAQ', href: '/#faq' },
] as const;
