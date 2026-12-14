import { APP_BUNDLE, BRAND, LINKS, REQUIREMENTS } from "@/brand";
import { Ico } from "../Icons";
import { Logo } from "../Logo";
import { CopyCommand } from "./CopyCommand";

export function Download() {
  return (
    <section id="download">
      <div className="wrap">
        <div className="head">
          <h2>Download it, then open it once</h2>
          <p className="lead">
            {BRAND.name} isn&apos;t notarized by Apple, so macOS asks you to confirm the first time you open it. Pick
            whichever of the three ways below you like. You only need one, and only once.
          </p>
        </div>

        <div className="dlgrid">
          <div className="price dlcard">
            <Logo size={64} />
            <div className="big" style={{ fontSize: 44 }}>{BRAND.name}</div>
            <p>Free and open source for Mac.</p>
            <dl>
              <div><dt>Requires</dt><dd>{REQUIREMENTS}</dd></div>
              <div><dt>Looks best on</dt><dd>macOS 26</dd></div>
              <div><dt>License</dt><dd>GPL-3.0</dd></div>
            </dl>
            <a className="btn primary" href={LINKS.download}>
              <Ico id="apple" />
              Download for Mac
            </a>
            <a className="more tlink" href={LINKS.repo} style={{ marginTop: 4 }}>
              Or build it from source
              <Ico id="arrow" />
            </a>
          </div>

          <ol className="opens">
            <li className="card opt">
              <div className="copy">
                <span className="num">A</span>
                <h3>Right-click, then Open</h3>
                <p>
                  Drag {APP_BUNDLE} to Applications. Control-click (or right-click) it, choose <b>Open</b>, then
                  <b> Open</b> again in the box that appears.
                </p>
              </div>
            </li>
            <li className="card opt">
              <div className="copy">
                <span className="num">B</span>
                <h3>Open Anyway in System Settings</h3>
                <p>Open the app once and let macOS say no. Then go here and press the button next to {BRAND.name}:</p>
                <div className="path">
                  <span>System Settings</span>›<span>Privacy &amp; Security</span>›<span>Open Anyway</span>
                </div>
              </div>
            </li>
            <li className="card opt">
              <div className="copy">
                <span className="num">C</span>
                <h3>One line in Terminal</h3>
                <p>This clears the quarantine flag macOS put on the download. Then open the app as usual.</p>
                <CopyCommand command={`xattr -dr com.apple.quarantine /Applications/${APP_BUNDLE}`} />
              </div>
            </li>
          </ol>
        </div>

        <div className="finderon">
          <span className="num"><Ico id="check" /></span>
          <div>
            <h3>Then switch it on in Finder</h3>
            <p>
              After you sign in, macOS asks you to allow the drive once, as it does for every cloud drive. Turn on{" "}
              {BRAND.name} here and it appears in the Finder sidebar:
            </p>
            <div className="path">
              <span>System Settings</span>›<span>General</span>›<span>Login Items &amp; Extensions</span>›<span>File Providers</span>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
