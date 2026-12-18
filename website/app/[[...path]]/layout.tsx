import "@fontsource-variable/inter";
import "@fontsource/ibm-plex-mono/latin-500.css";
import "../globals.css";
import { parsePath } from "../locales";

export default async function Layout({ children, params }: LayoutProps<"/[[...path]]">) {
  const { path } = await params;
  return (
    <html lang={parsePath(path).locale}>
      <body>{children}</body>
    </html>
  );
}
