import { BRAND, LINKS, REQUIREMENTS } from "@/brand";
import { DemoStage } from "../finder-demo/FinderDemo";
import { Ico } from "../Icons";

export function Hero() {
  return (
    <section id="top" className="hero">
      <div className="wrap" data-enter>
        <a className="notice" href={LINKS.repo}>
          <b>GPL-3.0</b>Free and open source on GitHub
        </a>
        <h1>
          An Actual Open Mount for your Mac <span>completely Free</span>
        </h1>
        <p className="lead">
          {BRAND.name} puts your own cloud storage in Finder, encrypted on your Mac before it uploads. Works with Google Drive, Dropbox, Cloudflare R2 and Backblaze B2.
        </p>
        <div className="cta">
          <a className="btn primary" href={LINKS.download}>
            <Ico id="apple" />
            Download for Mac
          </a>
          <a className="btn second" href="#demo-stage">
            Try the demo
            <Ico id="arrow" className="ar" />
          </a>
        </div>
        <p className="small">
          {REQUIREMENTS} · looks best on macOS 26 · <a className="tlink" href="#download">First-open steps</a>
        </p>
        <DemoStage />
      </div>
    </section>
  );
}
