import { LINKS } from "@/brand";
import { Ico } from "../Icons";

const INCL = [
  "A drive in the Finder sidebar",
  "Encryption on your Mac before upload",
  "Encrypted file names",
  "Files stream on demand",
  "Keep Downloaded and Remove Download",
  "Recently Deleted for 30 days (Google Drive)",
  "File versions (Google Drive)",
  "Quick search with ⌃⌥O",
  "Expiring share links (Google Drive)",
  "One password and a recovery key",
  "No account with us, no servers that see your files",
  "Source code you can read",
];

export function Free() {
  return (
    <section id="free">
      <div className="wrap">
        <div className="head">
          <h2>Free to use with the cloud storage you already have</h2>
          <p className="lead">There are no plans and no account with us. The app is GPL-3.0 licensed, and the storage comes from your own Google or Cloudflare account.</p>
        </div>
        <div className="free">
          <div className="card incl">
            <p>Every feature is included</p>
            <ul>
              {INCL.map((t) => (
                <li key={t}><Ico id="check" />{t}</li>
              ))}
            </ul>
          </div>
          <div className="price">
            <div className="big">$0<small>for every feature</small></div>
            <p>Read it, fork it or build it yourself.</p>
            <dl>
              <div><dt>Storage</dt><dd>Your own cloud</dd></div>
              <div><dt>License</dt><dd>GPL-3.0</dd></div>
              <div><dt>Account with us</dt><dd>None</dd></div>
            </dl>
            <a className="btn primary" href={LINKS.download}>
              <Ico id="apple" />
              Download for Mac
            </a>
          </div>
        </div>
      </div>
    </section>
  );
}
