import type { Metadata } from "next";
import { SlimFooter } from "@/components/Footer";
import { BRAND } from "@/brand";

export const metadata: Metadata = { title: "Page not found" };

export default function NotFound() {
  return (
    <>
      <main id="main" className="notfound">
        <div className="wrap">
          <p className="eyebrow">404</p>
          <h1>That page isn&apos;t here</h1>
          <p className="lead">The link may be old or mistyped. Nothing is lost: {BRAND.name} and your files are where you left them.</p>
          <div className="cta" style={{ justifyContent: "flex-start" }}>
            <a className="btn primary" href="/">Back to the home page</a>
            <a className="btn second" href="/privacy">Privacy policy</a>
          </div>
        </div>
      </main>
      <SlimFooter />
    </>
  );
}
