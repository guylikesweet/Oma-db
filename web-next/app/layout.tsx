import type { Metadata, Viewport } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "OmaSales | Business Operations",
  description: "Private Oma Group sales and business operations workspace.",
  applicationName: "OmaSales",
  robots: { index: false, follow: false },
};

export const viewport: Viewport = {
  themeColor: "#087b56",
  width: "device-width",
  initialScale: 1,
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
