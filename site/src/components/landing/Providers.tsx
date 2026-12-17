import { Ico } from "../Icons";
import { CloudflareIcon } from "../CloudflareIcon";
import { DriveIcon } from "../DriveIcon";
import { BackblazeIcon, DropboxIcon } from "../ProviderIcons";

type Provider = {
  name: string;
  mark: React.ReactNode;
  need: string;
  connect: string;
  has: string[];
  lacks: string[];
  soon?: boolean;
};

// Recently Deleted on R2, B2 and Dropbox is Lockling's own: deleted files
// wait, encrypted, in a trash folder inside your storage for 30 days.
const BASE = ["Finder drive", "Encrypted on your Mac", "Recently Deleted"];
const LACKS = ["No version history", "No share links for now"];

const PROVIDERS: Provider[] = [
  {
    name: "Google Drive",
    mark: <DriveIcon width={30} />,
    need: "A Google account. 15 GB free.",
    connect: "Sign in with Google",
    has: [...BASE, "Version history", "Share links"],
    lacks: [],
  },
  {
    name: "Cloudflare R2",
    mark: <CloudflareIcon width={34} />,
    need: "A Cloudflare account with R2. 10 GB free, then pay-as-you-go.",
    connect: "Sign in with Cloudflare, pick a private bucket",
    has: BASE,
    lacks: LACKS,
  },
  {
    name: "Backblaze B2",
    mark: <BackblazeIcon width={28} />,
    need: "A Backblaze account. 10 GB free, then pay-as-you-go.",
    connect: "Paste an application key for one private bucket",
    has: BASE,
    lacks: LACKS,
  },
  {
    name: "Dropbox",
    mark: <DropboxIcon width={30} />,
    need: "A Dropbox account. 2 GB free.",
    connect: "Sign in with Dropbox. Lockling sees only its own folder",
    has: BASE,
    lacks: LACKS,
  },
];

export function Providers() {
  return (
    <section id="clouds">
      <div className="wrap">
        <div className="head">
          <h2>Where your files can live</h2>
          <p className="lead">
            Pick the cloud you already use. Everything is encrypted on your Mac before it uploads, and deleted files wait
            in Recently Deleted for 30 days, whichever you choose.
          </p>
        </div>
        <div className="pgrid">
          {PROVIDERS.map((p) => (
            <article className="card pcard" key={p.name}>
              <div className="phead">
                <span className="pmark">{p.mark}</span>
                <h3>{p.name}</h3>
                {p.soon ? <span className="psoon">Coming soon</span> : null}
              </div>
              <dl className="pinfo">
                <div><dt>You need</dt><dd>{p.need}</dd></div>
                <div><dt>To connect</dt><dd>{p.connect}</dd></div>
              </dl>
              <ul className="plist">
                {p.has.map((t) => (
                  <li key={t}><Ico id="check" />{t}</li>
                ))}
                {p.lacks.map((t) => (
                  <li key={t} className="lack"><Ico id="x" />{t}</li>
                ))}
              </ul>
            </article>
          ))}
        </div>
        <p className="plannote">More providers are on the way.</p>
      </div>
    </section>
  );
}
