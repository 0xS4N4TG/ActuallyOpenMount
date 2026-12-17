import { BRAND, LINKS, REQUIREMENTS } from "@/brand";
import { Ico } from "./Icons";
import { Logo } from "./Logo";

export function FooterLinks() {
  return (
    <>
      <div className="flinks">
        <div className="fbrand">
          <a className="brand" href="/">
            <Logo size={30} />
            <span>{BRAND.name}</span>
          </a>
          <p>An encrypted drive in the Finder sidebar, backed by your own cloud storage.</p>
        </div>
        <div>
          <h4>Product</h4>
          <ul>
            <li><a href="/#demo-stage">Demo</a></li>
            <li><a href="/#features">Features</a></li>
            <li><a href="/#security">How it works</a></li>
            <li><a href="/#compare">What each side sees</a></li>
          </ul>
        </div>
        <div>
          <h4>Help</h4>
          <ul>
            <li><a href="/#download">Download and first open</a></li>
            <li><a href="/#faq">Questions</a></li>
            <li><a href={LINKS.issues}>Report a bug</a></li>
          </ul>
        </div>
        <div>
          <h4>Project</h4>
          <ul>
            <li><a href={LINKS.repo}>GitHub</a></li>
            <li><a href="/changelog">Changelog</a></li>
            <li><a href={LINKS.releases}>Releases</a></li>
            <li><a href="/privacy">Privacy policy</a></li>
            <li><a href={LINKS.author}>@0xS4N4TG on X</a></li>
            <li><a href={LINKS.coffee}>Buy me a coffee</a></li>
          </ul>
        </div>
      </div>
      <div className="legal">
        <span>© 2026 {BRAND.name} · GPL-3.0 licensed</span>
        <span>Not affiliated with Google, Cloudflare or Apple.</span>
      </div>
    </>
  );
}

// The closing footer of the landing page, with the big statement.
export function FullFooter() {
  return (
    <footer className="closing">
      <div className="wrap">
        <div className="ftop">
          <p className="fstate">Only you hold the key to your files.</p>
          <div className="fright">
            <a className="btn primary" href={LINKS.download}>
              <Ico id="apple" />
              Download for Mac
            </a>
            <span className="small" style={{ margin: 0 }}>Free · {REQUIREMENTS}</span>
          </div>
        </div>
        <dl className="fspec">
          <div><dt>Encryption</dt><dd>On your Mac, before upload</dd></div>
          <div><dt>Who holds the key</dt><dd>Only you</dd></div>
          <div><dt>Where files live</dt><dd>Your own Google Drive, Dropbox, R2 or B2</dd></div>
        </dl>
        <FooterLinks />
      </div>
    </footer>
  );
}

// A shorter footer for the other pages.
export function SlimFooter() {
  return (
    <footer className="closing slim">
      <div className="wrap">
        <FooterLinks />
      </div>
    </footer>
  );
}

