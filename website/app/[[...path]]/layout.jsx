import "@fontsource-variable/inter";
import "@fontsource/ibm-plex-mono/latin-500.css";
import "../globals.css";

export default async function Layout({ children, params }) {
  const { path } = await params;
  return (
    <html lang={path?.[0] ?? "en"}>
      <body>{children}</body>
    </html>
  );
}
