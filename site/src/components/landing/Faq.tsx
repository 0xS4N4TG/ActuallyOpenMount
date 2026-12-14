import { APP_BUNDLE, BRAND, LINKS, REQUIREMENTS } from "@/brand";
import { Ico } from "../Icons";

const FAQ: [string, string][] = [
  [
    "Can Google read my files?",
    "No. Contents and names are encrypted on your Mac before they upload. Google stores the encrypted copy and can see approximate sizes and when files change, but not what they are or what they are called.",
  ],
  [
    "Is it really free?",
    "Yes. The app is open source under the GPL-3.0 license, with no paid plan and no account with us. Storage comes from your own Google account.",
  ],
  [
    "What if I lose my Mac?",
    "Your files are in your Google Drive. On a new Mac, install the app, sign in with Google and type your password.",
  ],
  [
    "What if I forget my password?",
    "Use your recovery key to get back in and choose a new password. If you lose both, nobody can decrypt your files, including us.",
  ],
  [
    "Why does macOS ask me before it opens?",
    `The app isn't notarized by Apple. Right-click it and choose Open, or use Open Anyway in System Settings → Privacy & Security, or run xattr -dr com.apple.quarantine /Applications/${APP_BUNDLE} in Terminal. You only need one of them, once.`,
  ],
  [
    "Can it see the rest of my Drive?",
    "No. It uses Google's drive.file and drive.appdata permissions, so it can only see files it created. That also means your existing Drive files don't appear in the encrypted drive.",
  ],
  [
    "Can I open my files on drive.google.com or my phone?",
    "You'll see encrypted files with scrambled names. To read them, open them through the app on your Mac, or send yourself a share link.",
  ],
  [
    "Does it fill up my Mac?",
    "Files take no space until you open them. Keep Downloaded holds a file on your Mac, and Remove Download frees the space again.",
  ],
  [
    "How do share links work?",
    "Sharing makes a separate encrypted copy in your Drive. The link carries its key after the “#”, which browsers never send to a server, so the recipient decrypts in their browser with no account. A link can be for one file or a folder (downloaded as a .zip) and expires after up to 90 days.",
  ],
  [
    "Does the app collect anything?",
    `No. ${BRAND.name} has no analytics, tracking, ads or crash reporting, and it talks only to Google Drive. Share links add one small function on our site, described in the privacy policy.`,
  ],
  [
    "Which Macs does it run on?",
    `${REQUIREMENTS}. It looks best on macOS 26.`,
  ],
];

export function Faq() {
  return (
    <section className="tint" id="faq">
      <div className="wrap faqgrid">
        <div>
          <h2>Questions about keys, space and Google</h2>
          <p className="lead">Short answers here. For anything else, open an issue on GitHub.</p>
          <a className="more tlink" href={LINKS.issues}>
            Ask on GitHub
            <Ico id="arrow" />
          </a>
        </div>
        <div>
          {FAQ.map(([q, a], i) => (
            <details key={q} open={i === 0}>
              <summary>
                <span className="q">{String(i + 1).padStart(2, "0")}</span>
                <span>{q}</span>
              </summary>
              <p>{a}</p>
            </details>
          ))}
        </div>
      </div>
    </section>
  );
}
