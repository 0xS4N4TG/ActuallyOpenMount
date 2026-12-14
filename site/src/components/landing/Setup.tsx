import { APP_BUNDLE, BRAND } from "@/brand";
import { Ico } from "../Icons";
import { Illo } from "../Illo";
import { Logo } from "../Logo";
import { Win } from "./Win";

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
          <p className="lead">You need a Mac and a Google account. You pick one password, and you save one recovery key.</p>
        </div>
        <div className="steps">
          <Card
            n={1}
            art="download"
            title="Download and open the app"
            viz={
              <Win title="Privacy & Security">
                <div className="mbody" style={{ fontSize: 13 }}>
                  <p style={{ margin: "0 0 10px", color: "var(--p-muted)" }}>“{APP_BUNDLE}” was blocked to protect your Mac.</p>
                  <span className="fakebtn" style={{ background: "var(--p-surface)", color: "var(--p-ink)" }}>Open Anyway</span>
                </div>
              </Win>
            }
          >
            <p>
              The app isn&apos;t notarized, so macOS asks once before the first open. The steps are in{" "}
              <a className="tlink" href="#download" style={{ color: "var(--p-ink)", fontWeight: 500 }}>Download</a>.
            </p>
          </Card>
          <Card
            n={2}
            art="signin"
            title="Sign in with Google"
            viz={
              <Win title="accounts.google.com">
                <div className="mbody">
                  <div className="gbtn"><span className="gdot" />Sign in with Google</div>
                  <div className="scope">
                    <div><Ico id="check" />See and change files this app creates</div>
                    <div><Ico id="check" />Keep its key in a hidden app folder</div>
                  </div>
                </div>
              </Win>
            }
          >
            <p>Your browser opens Google&apos;s own page. The app can only touch files it made, never the rest of your Drive.</p>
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
