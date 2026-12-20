import type { Metadata, Viewport } from 'next';
import '../src/styles.css';
import '../src/functional.css';
import '../src/console.css';
import '../src/theme.css';

export const metadata: Metadata = {
  title: 'Loop Music — Artist Portal',
  description: 'Manage your music releases, royalties, payments, and distribution with Loop Music.',
  icons: {
    icon: '/loop-music-logo.png',
    shortcut: '/loop-music-logo.png',
    apple: '/loop-music-logo.png',
  },
};

export const viewport: Viewport = {
  themeColor: '#d9d9d9',
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
