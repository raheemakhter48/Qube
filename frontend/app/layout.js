import '../styles.css';

export const metadata = {
  title: 'Qube | Web Player',
  description: 'Explore music, build a queue, and listen in Qube.',
  referrer: 'no-referrer',
  manifest: '/manifest.json',
  icons: {
    icon: '/qube-logo.jpg',
    apple: '/qube-logo.jpg',
  },
};

export const viewport = {
  themeColor: '#1ed760',
};

export default function RootLayout({ children }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
