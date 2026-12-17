import { APP_BUNDLE, BRAND } from "@/brand";
import { Ico } from "../Icons";
import { Illo } from "../Illo";
import { Logo } from "../Logo";
import { Win } from "./Win";
import { CopyCommand } from "./CopyCommand";

function Card({ n, art, title, viz, children }: { n: number; art: string; title: string; viz: React.ReactNode; children: React.ReactNode }) {
  return (
    <article className="card">
      <div className="viz">{viz}</div>
      <div className="copy">
        <div className="stephead">
          <span className="num">{n}</span>
          <Illo name={art} size={64} />
        </div>
        <h3>{title}</h3>
        {children}
      </div>
    </article>
  );
}

export function Setup() {
  return (
    <section id="setup">
      <div className="wrap">
        <div className="head">
          <h2>Setup takes four steps</h2>
          <p className="lead">You need a Mac and a Google or Cloudflare account. You pick one password, and you save one recovery key.</p>
        </div>
        <div className="steps">
          <Card
            n={1}
            art="download"
            title="Download and open the app"
            viz={
              <Win title="Terminal">
                <div className="mbody">
                  <CopyCommand term command={`xattr -dr com.apple.quarantine /Applications/${APP_BUNDLE}`} />
                </div>
              </Win>
            }
          >
            <p>
              The app isn&apos;t notarized by Apple, so run one line in Terminal before the first open. The full steps,
              and a no-Terminal way, are in{" "}
              <a className="tlink" href="#download" style={{ color: "var(--p-ink)", fontWeight: 500 }}>Download</a>.
            </p>
          </Card>
          <Card
            n={2}
            art="signin"
            title="Sign in with Google or Cloudflare"
            viz={
              <Win title="accounts.google.com">
                <div className="mbody">
                  <div className="gbtn"><svg className="gmark" width="18" height="18" viewBox="0 0 48 48" aria-hidden="true"><path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/><path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/><path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/><path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/></svg>Sign in with Google</div>
                  <div className="scope">
                    <div><Ico id="check" />See and change files this app creates</div>
                    <div><Ico id="check" />Keep its key in a hidden app folder</div>
                  </div>
                </div>
              </Win>
            }
          >
            <p>
              Your browser opens Google&apos;s own page. The app can only touch files it made, never the rest of your Drive.
              Using another cloud? Choose Connect Dropbox or Connect Cloudflare R2 and sign in, or paste a Backblaze B2 key for a private bucket.
            </p>
          </Card>
          <Card
            n={3}
            art="password"
            title="Choose a password"
            viz={
              <Win title={BRAND.name}>
                <div className="mbody">
                  <div className="field" style={{ marginBottom: 8 }}>••••••••••</div>
                  <div className="rkey" style={{ fontSize: 12.5 }}>7KQ2-WD9M-X4RP-HL6T…</div>
                  <div className="kv" style={{ marginTop: 10 }}>
                    <span>Recovery key</span>
                    <span className="tagok"><Ico id="check" />Saved</span>
                  </div>
                </div>
              </Win>
            }
          >
            <p>Pick a password and save the recovery key. It&apos;s shown once, so print it or keep it in a password manager.</p>
          </Card>
          <Card
            n={4}
            art="toggle"
            title="Turn it on in Finder"
            viz={
              <Win title="File Providers">
                <div className="mbody">
                  <div className="lrow" style={{ gridTemplateColumns: "28px minmax(0,1fr) auto" }}>
                    <Logo size={26} />
                    <span className="n">{BRAND.name}</span>
                    <span className="switch" role="img" aria-label="On" />
                  </div>
                </div>
              </Win>
            }
          >
            <p>macOS asks once, as it does for every cloud drive. Switch the app on here and the drive appears in the Finder sidebar:</p>
            <div className="path">
              <span>System Settings</span>›<span>General</span>›<span>Login Items &amp; Extensions</span>›<span>File Providers</span>
            </div>
          </Card>
        </div>
      </div>
    </section>
  );
}
