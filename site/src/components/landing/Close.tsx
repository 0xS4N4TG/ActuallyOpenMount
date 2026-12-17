import { BRAND, LINKS } from "@/brand";
import { Ico } from "../Icons";

export function Close() {
  return (
    <section className="close" id="get">
      <div className="wrap">
        <p className="word" aria-hidden="true">
          {BRAND.name}
          <span>.</span>
        </p>
        <h2 className="vh">Download the app</h2>
        <p className="lead">Download the app, sign in with Google or Cloudflare and choose a password. Your encrypted drive appears in Finder.</p>
        <div className="cta">
          <a className="btn primary" href={LINKS.download}>
            <Ico id="apple" />
            Download for Mac
          </a>
          <a className="btn second" href={LINKS.repo}>
            <Ico id="gh" />
            View the source
          </a>
        </div>
      </div>
    </section>
  );
}
