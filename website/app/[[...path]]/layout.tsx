import "@fontsource-variable/inter";
import "@fontsource/ibm-plex-mono/latin-500.css";
import "../globals.css";
import { parsePath } from "../locales";
import { GoogleAnalytics } from "../../components/Analytics";

const measurementId = process.env.NEXT_PUBLIC_GA_MEASUREMENT_ID?.trim();

export default async function Layout({ children, params }: LayoutProps<"/[[...path]]">) {
  const { path } = await params;
  return (
    <html lang={parsePath(path).locale}>
      <body>
        {children}
        {measurementId && /^G-[A-Z0-9]+$/.test(measurementId) && (
          <GoogleAnalytics measurementId={measurementId} />
        )}
      </body>
    </html>
  );
}
