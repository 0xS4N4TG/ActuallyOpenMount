import { APP_BUNDLE, BRAND, LINKS, REQUIREMENTS } from "@/brand";
import { Ico } from "../Icons";
import { Logo } from "../Logo";
import { CopyCommand } from "./CopyCommand";
import changelog from "@/changelog.json";

const LATEST = changelog[0];

export function Download() {
  return (
    <section id="download">
      <div className="wrap">
        <div className="head">
          <h2>Download it, then open it once</h2>
          <p className="lead">
            {BRAND.name} isn&apos;t notarized by Apple, so macOS blocks the first open. One line in Terminal clears
            that. If you&apos;d rather not use Terminal, System Settings works too. You only need one, and only once.
          </p>
        </div>

        <div className="dlgrid">
          <div className="price dlcard">
            <Logo size={64} />
            <div className="big" style={{ fontSize: 44 }}>{BRAND.name}</div>
            <p>Free and open source for Mac.</p>
            <dl>
              <div><dt>Latest version</dt><dd><a href="/changelog">{LATEST.version}, what&apos;s new</a></dd></div>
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
                <span className="num">1</span>
                <h3>One line in Terminal <span className="rec">Recommended</span></h3>
                <p>
                  Drag {APP_BUNDLE} to Applications. Open Terminal (press ⌘ Space, type <b>Terminal</b>), paste this
                  line and press Return:
                </p>
                <CopyCommand command={`xattr -dr com.apple.quarantine /Applications/${APP_BUNDLE}`} />
                <p style={{ marginTop: 10 }}>
                  It removes the &ldquo;downloaded from the internet&rdquo; flag macOS put on the app. Nothing else
                  changes. Now open {BRAND.name} as usual.
                </p>
              </div>
            </li>
            <li className="card opt">
              <div className="copy">
                <span className="num">2</span>
                <h3>Or use System Settings</h3>
                <p>
                  Open the app once and let macOS block it. Then go here, press <b>Open Anyway</b> next to{" "}
                  {BRAND.name} and confirm with your Mac&apos;s password:
                </p>
                <div className="path">
                  <span>System Settings</span>›<span>Privacy &amp; Security</span>›<span>Open Anyway</span>
                </div>
              </div>
            </li>
          </ol>
        </div>

        <div className="notz" id="not-notarized">
          <span className="ic" aria-hidden="true">!</span>
          <div>
            <h3>Why macOS warns you: {BRAND.name} isn&apos;t notarized</h3>
            <p>
              Notarizing means paying Apple $99 a year for a developer ID and sending each build to Apple for a malware
              scan. {BRAND.name} is a free side project and hasn&apos;t done that yet, so macOS says it&apos;s from an
              unidentified developer, or that it can&apos;t check it for malware.
            </p>
            <ul>
              <li>The warning comes from the missing Apple signature. It doesn&apos;t mean anything was found in the app.</li>
              <li>
                All of the code is public. You can read it, or{" "}
                <a className="tlink" href={LINKS.repo} style={{ color: "var(--p-ink)", fontWeight: 500 }}>build the app yourself</a>{" "}
                instead of downloading it.
              </li>
              <li>Only clear the flag for a copy you downloaded from <b>{BRAND.domain}</b> or the GitHub releases page.</li>
            </ul>
          </div>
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
