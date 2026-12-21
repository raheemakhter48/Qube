import '../styles.css';

export const metadata = {
  title: 'Qube | Web Player',
  description: 'Explore music, build a queue, and listen in Qube.',
  referrer: 'no-referrer',
};

export default function RootLayout({ children }) {
  return <html lang="en"><body>{children}</body></html>;
}
